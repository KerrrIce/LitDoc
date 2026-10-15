// Floating result cards (PLAN.md §5.4): one borderless, non-activating NSPanel per result,
// with SwiftUI content in an NSHostingView. The stack sits in the bottom-right corner of the
// screen the pointer is on when a NEW card arrives (newest at the bottom, at most 5, 8 pt
// gaps, 16 pt from the edges) and stays on that screen for every later re-layout, so it never
// hops displays when the pointer moves while a card auto-hides; a disconnected display
// re-anchors it. Every card auto-hides 8 s after it appears, pausing while the pointer is
// over it (and, since J03b, while a Share menu is open, a share is running or Quick Look
// shows the card's file).
// Clop-like card (J03b round 2): fixed 196×148 pt, the file's picture as the background
// (scaled to fill, rounded corners, thin light border), a dark bottom gradient with the size
// line at rest; on hover the picture dims (dark HUD material) and round icon buttons float
// centred on it (Restore original, Show in Finder, Share) plus a file-name pill.
// J03e round 2 (user, 2026-10-13 — Cloppy's Quick Look offers no Markup, so the card
// interaction was simplified): a single click on a non-button area of a DONE card opens the
// file with its DEFAULT app (Preview today); no selection, no ⌘C, no Space/Quick Look, no
// double-click action, no click-to-collapse the overlay. The ⓧ close button (J03e) sits at
// the top-left corner on hover, and a drag in ANY direction is the file drag-out.
// Error cards: dark card, technical message, the ⓧ only. Cards are shown by PNGOptimizer
// results (one per result log line) and driven by
// DebugCommands.swift, which runs the very same code paths as the UI.
// J03c: share UIs never anchor on a card — an invisible, centred ShareAnchor window
// (ShareServices.swift) is their source window instead, so pickers and sheets stay fully on
// screen on the stack's display; every window Cloppy itself shows is gone again with the
// Quick Look removal (J03e r2), so FocusReturn went with it — nothing activates Cloppy any
// more except the Blip/LocalSend hand-off shares, which deliberately hand the focus away.
// J03d: Blip/LocalSend are hand-off services — their extension only forwards the file to
// their own app, so Cloppy yields activation to that app (before performing and again when
// the extension finishes) and activates the app explicitly if it never came forward;
// AirDrop/Mail keep today's behaviour (see ShareTarget.handOffBundleID).
// J02b round 2 (2026-10-13): LocalSend's share extension never delivers the file on this
// Mac, so its Share-menu item is no share any more — the card's file is opened WITH
// LocalSend.app (`openWithLocalSend`; log "share LocalSend: opened with …"), with the same
// cooperative yield first. Blip keeps its extension and hand-off exactly as before.
// J03d round 2: the card appears the moment the watcher ACCEPTS a file (before the stability
// wait) with a progress ring that estimates the pipeline's stages from the image's pixel
// count; the result (or error) replaces the ring on the same card, and only then does the
// 8 s auto-hide clock start.
// J03e: the share hand-off fix — the delegate's NSSharingService is NOT always the object
// share(with:) associated the target with (macOS may hand back a different instance; the
// association lookup then returned nil, so Blip/LocalSend fell into the system-service
// branch and the hand-off never ran). The card now remembers the ACTIVE share's ShareTarget
// itself, set in share(with:) right before perform and cleared in finishShare; the service
// object's title/identifier is only a fallback. `share-finish <i> <service> [ok|cancel]`
// drives the real delegate path with a freshly created service instance, without performing
// anything.
// J02b (2026-10-13): folder cards are about the COPY in the optimized dir — picture, Show in
// Finder, Share, drag-out and the click-open all point at it. "Restore original" changes no
// file any more: it puts the untouched original from the watched folder on the pasteboard
// (log "restored <original> to the clipboard") and stays greyed out for "Already optimal".

import AppKit
import Combine
import ImageIO
import SwiftUI

// What one card shows. Built by PNGOptimizer/PDFCompressor right where they write their
// result log line, so there is exactly one card per logged result.
struct ResultEvent {
    enum Kind {
        case folder     // a screenshot from a monitored folder (card file = the COPY)
        case dropped    // a PNG dropped on the zone (card file = the copy; no Restore)
        case pdf        // a compressed PDF (card file = the copy; warning when flagged)
        case skipped    // a re-dropped file that already carries the marker (J06, §5.5)
        case error
    }
    let kind: Kind
    let path: String        // the file the card is about (picture, drag-out, Show in Finder,
                            // click-open, Share) — for folder results the COPY in the optimized dir
    let status: String      // the status line, exactly as the card shows it
    let source: String?     // folder results: the untouched ORIGINAL in the watched folder; also
                            // the key that ties a result to its running card (which shows the original).
                            // Dropped PNGs (J05): the dropped original, same tie to its running card.
                            // PDFs (J06): the dropped original, same tie
    let original: String?   // "Restore original" puts this file on the pasteboard; nil = nothing
                            // to restore ("Already optimal", dropped PNGs — nothing was changed)
    let warning: String?    // J06 (§5.3 step 6): an orange line under the status naming the pages
                            // the render check flagged ("Check pages 9, 33"); nil = no warning

    init(kind: Kind, path: String, status: String, source: String?, original: String?,
         warning: String? = nil) {
        self.kind = kind
        self.path = path
        self.status = status
        self.source = source
        self.original = original
        self.warning = warning
    }

    var fileName: String { (path as NSString).lastPathComponent }
}

// Owns the stack: creates cards, lays them out, evicts and removes them. Main thread only.
final class ResultCards {
    static let cardWidth: CGFloat = 196    // Clop's card size (PLAN.md §5.4, FloatingResult.swift)
    static let cardHeight: CGFloat = 148
    static let cornerRadius: CGFloat = 14
    static let edgeMargin: CGFloat = 16    // distance from the screen's right and bottom edges
    static let gap: CGFloat = 8            // between two stacked cards
    static let maxCards = 5                // a 6th card removes the oldest
    static let autoHideAfter: TimeInterval = 8

    let pasteboardName: String?            // nil = the general pasteboard (Config --pasteboard)
    let shareAnchor: ShareAnchor            // J03c: every share UI anchors here, never a card

    private let config: Config
    private var cards: [Card] = []         // index 0 = oldest = top card (also the dump order)
    private var closedRunningPaths = Set<String>()   // J03d r2/J03e: ⓧ-closed while running — no result card
    private var stackScreenID: CGDirectDisplayID?   // the stack's screen; see currentStackScreen()
    private var screenParametersObserver: NSObjectProtocol?
    weak var dropZone: DropZone?           // J05: layoutStack keeps the zone above the top card

    init(config: Config) {
        self.config = config
        self.pasteboardName = config.pasteboardName
        self.shareAnchor = ShareAnchor(showInScreenshots: config.showInScreenshots)
        // A disconnected display re-anchors the stack at once instead of at the next re-layout.
        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.layoutStack() }
    }

    deinit {
        if let screenParametersObserver {
            NotificationCenter.default.removeObserver(screenParametersObserver)
        }
    }

    // PNGOptimizer.onResult delivers here (already on the main thread). The running card for
    // the same file (J03d r2) becomes the result card — never a second card for one file; the
    // tie is the ORIGINAL path (the running card shows it, the result names the copy in its
    // `source`). A file whose running card was closed (ⓧ or eviction, J03e) stays cardless.
    func show(_ event: ResultEvent) {
        let key = event.source ?? event.path
        if let running = cards.first(where: { !$0.isDone && $0.event.path == key }) {
            running.finalize(with: event)
            return
        }
        if closedRunningPaths.contains(key) {
            closedRunningPaths.remove(key)   // this result is consumed; a NEW run shows a card
            return
        }
        addCard(event: event, running: false)
    }

    // FolderWatcher's accept callback (main thread, J03d r2): the card appears NOW — while the
    // file may still be settling and the tools have not run — with the picture ImageIO can
    // decode so far (a dark placeholder when it cannot) and the progress ring. A repeat call
    // for a path that is already running does nothing. J06: PDF drops use the same path with
    // pdf: true — a "Compressing…" card whose picture is the first page (loaded off-main).
    func showRunning(path: String, pdf: Bool = false) {
        closedRunningPaths.remove(path)   // a genuinely new run of this path shows its card again
        guard !cards.contains(where: { !$0.isDone && $0.event.path == path }) else { return }
        addCard(event: ResultEvent(kind: pdf ? .pdf : .folder, path: path,
                                   status: pdf ? "Compressing…" : "Optimising…",
                                   source: nil, original: nil),
                running: true)
    }

    // The watcher re-queued a file that changed during optimisation (main thread): the same
    // card keeps running, back at the waiting stage — the ring never restarts from zero.
    func retryRunning(path: String) {
        cards.first(where: { !$0.isDone && $0.event.path == path })?
            .setOptimiseStage(.waiting)
    }

    // PNGOptimizer.onStage delivers here (main thread): advance that file's running card.
    func setStage(path: String, stage: PNGOptimizer.Stage) {
        cards.first(where: { !$0.isDone && $0.event.path == path })?.setOptimiseStage(stage)
    }

    // PDFCompressor.onStage delivers here (main thread, J06): advance that PDF's running
    // card. `pages` scales the ring's estimate (§5.3 step 7).
    func setCompressStage(path: String, stage: PDFCompressor.Stage, pages: Int) {
        cards.first(where: { !$0.isDone && $0.event.path == path })?
            .setCompressStage(stage, pages: pages)
    }

    private func addCard(event: ResultEvent, running: Bool) {
        let card = Card(event: event, config: config, owner: self, running: running)
        cards.append(card)
        stackScreenID = ResultCards.screenID(of: ResultCards.pointerScreen())   // a new card anchors the stack
        card.orderIn()
        while cards.count > ResultCards.maxCards {
            evictOldest()                 // a 6th card removes the oldest
        }
        layoutStack()
    }

    // The oldest card leaves the stack; a RUNNING one counts as closed-while-running, so its
    // eventual result never pops a new card up (J03d r2).
    private func evictOldest() {
        let evicted = cards.removeFirst()
        if !evicted.isDone { closedRunningPaths.insert(evicted.event.path) }
        evicted.close()
    }

    var count: Int { cards.count }

    func card(at index: Int) -> Card? {
        index >= 0 && index < cards.count ? cards[index] : nil
    }

    // A card closed itself (ⓧ button — running cards too, J03d r2 — or auto-hide): drop it
    // and close the gap. A running card's result stays cardless: the optimisation itself
    // keeps going and the clipboard still gets it.
    func remove(_ card: Card) {
        guard let index = cards.firstIndex(where: { $0 === card }) else { return }
        cards.remove(at: index)
        if !card.isDone { closedRunningPaths.insert(card.event.path) }
        card.close()
        layoutStack()
    }

    // (Removed in J03e round 2: card selection and Quick Look — the user dropped ⌘C/Space;
    // a click opens the file with its default app instead, and no window of Cloppy's own
    // remains, so FocusReturn and the QL controller went with them.)

    // MARK: - layout — the one place that positions the stack (job J05 puts the drop zone
    // directly above it, so it must keep working through this method only).

    func layoutStack() {
        defer { dropZone?.cardsChanged() }   // J05: the zone stays glued above the (maybe gone) stack
        // (audit small #7) With no card on screen there is no stack: a screen-parameter
        // change must do nothing AND log nothing — "stack screen disconnected …" used to
        // fire on every display sleep/wake with all cards long gone. The next card anchors
        // the stack afresh anyway (addCard sets the screen).
        guard !cards.isEmpty else { return }
        guard let visible = currentStackScreen()?.visibleFrame else { return }
        let x = visible.maxX - ResultCards.cardWidth - ResultCards.edgeMargin
        var y = visible.minY + ResultCards.edgeMargin
        // cards[0] is the oldest = top; the newest (last) sits on the bottom edge.
        for card in cards.reversed() {
            let height = card.panel.frame.height
            card.panel.setFrame(
                NSRect(x: x, y: y, width: ResultCards.cardWidth, height: height), display: true
            )
            y += height + ResultCards.gap
        }
    }

    // The stack's screen is chosen only when a NEW card arrives (the pointer's screen then,
    // NSScreen.main as fallback); every other re-layout — removal, gap closing — keeps it,
    // so the stack never hops displays just because the pointer moved while a card auto-hid
    // (J03b round 3). If that display is disconnected, the next layout re-anchors to the
    // pointer's screen (didChangeScreenParametersNotification calls layoutStack immediately).
    private func currentStackScreen() -> NSScreen? {
        if let id = stackScreenID,
           let screen = NSScreen.screens.first(where: { ResultCards.screenID(of: $0) == id }) {
            return screen
        }
        if stackScreenID != nil {
            Log.write("stack screen disconnected, re-anchoring to the pointer's screen")
        }
        let screen = ResultCards.pointerScreen()
        stackScreenID = ResultCards.screenID(of: screen)
        return screen
    }

    // The stack's visible frame — the drag-release edge and the slide-off target use the
    // screen the stack is actually on, not the pointer's.
    func stackVisibleFrame() -> NSRect? {
        currentStackScreen()?.visibleFrame
    }

    // `screen-change [drop]` (J10, tests): the display-parameter notification the system
    // sends, optionally after forgetting the stack's screen — what a real disconnect does.
    func debugScreenChange(drop: Bool) {
        if drop { stackScreenID = 4_294_967_295 }   // a CGDirectDisplayID nothing reports
        NotificationCenter.default.post(
            name: NSApplication.didChangeScreenParametersNotification, object: NSApplication.shared
        )
    }

    // The screen the pointer is on, falling back to NSScreen.main — used when a new card
    // anchors the stack, and for the backing scale of its picture.
    static func pointerScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSPointInRect(mouse, $0.frame) } ?? NSScreen.main
    }

    // Display IDs survive NSScreen instances being recreated across queries.
    static func screenID(of screen: NSScreen?) -> CGDirectDisplayID? {
        guard let screen else { return nil }
        return (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
            .uint32Value
    }

    // J05: the drop zone sits directly above the stack's TOP card (same 8 pt gap) when the
    // stack is on that screen; nil when the stack is empty or on another screen — then the
    // zone takes the bottom-right corner itself.
    func topCardFrame(on screenID: CGDirectDisplayID) -> NSRect? {
        guard stackScreenID == screenID, let top = cards.first else { return nil }
        return top.panel.frame
    }

    // MARK: - debug channel commands (DebugCommands.swift hands these over)

    func handle(_ command: String) {
        let parts = command.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        switch parts.first {
        case "dump":
            dump()
        case "snapshot" where parts.count == 2:
            snapshot(to: parts[1])
        case "click" where parts.count == 2:
            guard let card = card(at: parts[1], command: command) else { break }
            card.singleClick()                 // exactly the code path of a click on the body
        case "click-real" where parts.count == 2:
            // `click-real <i>` (J03e r2): a real mouse down/up (clickCount 1) at the card's
            // centre through the panel's sendEvent — the hit-test path a real click on the
            // picture takes while the overlay is hidden (not hovered).
            guard let card = card(at: parts[1], command: command) else { break }
            card.deliverDebugRealClick()
        case "share-menu" where parts.count == 2:
            guard let card = card(at: parts[1], command: command) else { break }
            card.logShareMenu(index: Int(parts[1]) ?? 0)
        case "action" where parts.count == 3, "hover" where parts.count == 3, "drag" where parts.count == 2:
            guard let card = card(at: parts[1], command: command) else { break }
            handleCardCommand(card, index: Int(parts[1]) ?? 0, verb: parts.count > 2 ? parts[2] : nil)
        case "drag-item" where parts.count == 2:
            // `drag-item <i>` (J05): the pasteboard types the card's drag-out item writes —
            // the file URL plus Cloppy's marker type, so dragging a card never shows the zone.
            guard let card = card(at: parts[1], command: command) else { break }
            Log.write("drag-item \(parts[1]) \(card.dragItemDescription())")
        case "share-finish" where parts.count == 3 || parts.count == 4:
            // `share-finish <i> <service> [ok|cancel]` (J03e): share(with:)'s bookkeeping for
            // that service WITHOUT performing anything, then the card's own delegate callback
            // with a FRESH service instance — the real path macOS takes when it hands back a
            // different object than perform() was called on.
            guard let card = card(at: parts[1], command: command) else { break }
            let outcome = parts.count == 4 ? parts[3] : "ok"
            guard outcome == "ok" || outcome == "cancel" else {
                Log.write("debug: unknown share-finish outcome: \(outcome)")
                break
            }
            card.debugShareFinish(service: parts[2], ok: outcome == "ok")
        case "close-click" where parts.count == 2:
            // `close-click <i>` (J03e): a real mouse down/up at the ⓧ's frame through the
            // panel's sendEvent — proves the button is hit-testable at the card's corner.
            guard let card = card(at: parts[1], command: command) else { break }
            card.deliverDebugCloseClick()
        case "screen-change" where parts.count == 1 || parts.count == 2:
            // `screen-change [drop]` (J10): post the very notification a display change
            // sends — with `drop`, the stack's screen id is first set to one no display
            // reports, the state a real disconnect leaves behind. With no card on screen
            // nothing must happen and nothing must be logged (audit small #7).
            debugScreenChange(drop: parts.count == 2 && parts[1] == "drop")
        case "share-anchor" where parts.count == 2:
            guard let card = card(at: parts[1], command: command) else { break }
            card.logShareAnchor()
        case "share-plan" where parts.count == 3:
            guard let card = card(at: parts[1], command: command) else { break }
            card.logSharePlan(service: parts[2])
        case "share-pick" where parts.count == 3:
            // `share-pick <i> <service>` (J02b round 2): the menu item's action — LocalSend
            // only (dry-open only; see Card.debugSharePick).
            guard let card = card(at: parts[1], command: command) else { break }
            card.debugSharePick(service: parts[2])
        case "drag" where parts.count == 4:
            // `drag <i> <dx> <steps>`: a synthetic drag through the real event path (J03d r2)
            guard let card = card(at: parts[1], command: command) else { break }
            guard let dx = Double(parts[2]), let steps = Int(parts[3]),
                  steps >= 1, steps <= 100 else {
                Log.write("debug: unknown drag spec: \(parts[2]) \(parts[3])")
                break
            }
            card.deliverDebugDrag(dx: CGFloat(dx), steps: steps)
        default:
            Log.write("debug: unknown command: \(command)")
        }
    }

    // Shared lookup for the "<verb> <index> …" commands; logs like J03 did when there is no
    // such card.
    private func card(at rawIndex: String, command: String) -> Card? {
        guard let index = Int(rawIndex), let card = card(at: index) else {
            Log.write("debug: no card \(rawIndex) for: \(command)")
            return nil
        }
        return card
    }

    private func handleCardCommand(_ card: Card, index: Int, verb: String?) {
        switch verb {
        case "restore": card.perform(.restore)      // exactly the code path of the button
        case "show": card.perform(.show)
        case "close": card.performClose()           // the ⓧ's code path (J03e)
        case "on": card.setHovered(true)            // exactly the code path of the tracking area
        case "off": card.setHovered(false)
        case nil:
            Log.write("drag \(index) \(card.dragDescription())")
        default:
            Log.write("debug: unknown verb: \(verb ?? "")")
        }
    }

    // One line per visible card, top to bottom, then the count (tests/J03.sh parses this).
    // visible= reports the STACK's screen (which new cards choose), not the pointer's.
    // state/progress (J03d r2): running cards and their ring value, 0.00–1.00.
    private func dump() {
        let visibleText = currentStackScreen().map { rectText($0.visibleFrame) } ?? "0,0,0,0"
        for (index, card) in cards.enumerated() {
            let frame = card.panel.frame
            let kind: String
            switch card.event.kind {
            case .folder: kind = "folder"
            case .dropped: kind = "dropped"
            case .pdf: kind = "pdf"
            case .skipped: kind = "skipped"
            case .error: kind = "error"
            }
            let sharing = card.panel.sharingType == .readOnly ? "readOnly" : "none"
            let warning = card.model.warning.map { " warning=\"\($0)\"" } ?? ""
            let line = "card \(index) kind=\(kind)"
                + " file=\(card.event.fileName)"
                + " status=\"\(card.status)\""
                + warning
                + " frame=\(rectText(frame))"
                + " visible=\(visibleText)"
                + " sharing=\(sharing)"
                + " level=\(card.panel.level.rawValue)"
                + " hovered=\(card.hovered)"
                + " hidesIn=\(card.hidesInText)"
                + " overlay=\(card.overlayText)"
                + " buttons=\(card.buttonTitles.joined(separator: "|"))"
                + " state=\(card.model.state == .running ? "running" : "done")"
                + String(format: " progress=%.2f", card.model.progress)
            Log.write(line)
        }
        Log.write("cards \(cards.count)")
    }

    // Renders each card's view into <folder>/card-<index>.png — bitmapImageRepForCachingDisplay
    // + cacheDisplay, so no screen recording permission is needed (job J03). The cards render
    // whatever state they are in (rest or hover overlay shown), so a snapshot set taken
    // between `hover <i> on` and off shows both looks (J03b round 2, simplified J03e r2).
    private func snapshot(to folder: String) {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for (index, card) in cards.enumerated() {
            let path = "\(folder)/card-\(index).png"
            if let data = card.renderPNG() {
                do { try data.write(to: URL(fileURLWithPath: path)) } catch {
                    Log.write("snapshot \(path) failed: cannot write: \(error)")
                    continue
                }
                Log.write("snapshot \(path)")
            } else {
                Log.write("snapshot \(path) failed: cannot render")
            }
        }
    }

    func rectText(_ rect: NSRect) -> String {
        "\(Int(rect.minX.rounded())),\(Int(rect.minY.rounded())),"
            + "\(Int(rect.width.rounded())),\(Int(rect.height.rounded()))"
    }
}

// MARK: - one card

// What the SwiftUI view observes. Deliberately holds NO strong reference back to Card:
// Card owns panel → hosting view → CardView → this model, so a model→card strong link would
// keep a closed card (with its picture) alive forever. Only ResultCards' array keeps cards
// alive while they are shown; the weak card pointer is non-nil exactly until then.
final class CardModel: ObservableObject {
    enum CardState { case running, done }   // J03d r2: the ring face vs the result face

    let fileName: String
    @Published private(set) var isError: Bool
    @Published private(set) var thumbnail: NSImage?   // replaced when a better decode is possible
    @Published private(set) var status: String
    @Published private(set) var restoreDisabled: Bool
    @Published private(set) var warning: String?    // J06: the orange line under the status
    @Published private(set) var overlayShown = false  // the hover veil + button row (J03e r2: no collapsed state any more)
    @Published private(set) var state: CardState = .done          // J03d r2
    @Published private(set) var progress: Double = 0              // the ring, 0…1 (J03d r2)
    @Published private(set) var actions: [Card.CardAction]        // J05: dropped cards have no Restore
    fileprivate weak var card: Card?     // set by Card right after init

    var isRunning: Bool { state == .running }

    init(fileName: String, isError: Bool, status: String, restoreDisabled: Bool,
         thumbnail: NSImage?, state: CardState = .done,
         actions: [Card.CardAction] = Card.buttonActions) {
        self.fileName = fileName
        self.isError = isError
        self.status = status
        self.restoreDisabled = restoreDisabled
        self.thumbnail = thumbnail
        self.state = state
        self.actions = actions
        if state == .done { progress = 1 }   // result cards are complete from the start
    }

    // The buttons go back through the card (no-op once it is gone).
    func perform(_ action: Card.CardAction) { card?.perform(action) }

    // The optimisation result replaces the running face: status, error/restore state and a
    // fresh picture of the finished file (for folder results the copy in the optimized dir);
    // the ring completes (J03d r2). J06: the render-check warning lands with it.
    fileprivate func apply(_ event: ResultEvent, thumbnail: NSImage?) {
        isError = event.kind == .error
        restoreDisabled = event.original == nil
        status = event.status
        warning = event.warning
        actions = Card.actions(for: event.kind)   // J05: a dropped result drops the Restore button
        if let thumbnail { self.thumbnail = thumbnail }   // nil keeps the running card's picture
        state = .done
        progress = 1
    }

    fileprivate func setStatus(_ text: String) { status = text }
    fileprivate func disableRestore() { restoreDisabled = true }
    fileprivate func setOverlayShown(_ value: Bool) { overlayShown = value }
    fileprivate func setProgress(_ value: Double) { progress = value }
    fileprivate func setThumbnail(_ image: NSImage?) { thumbnail = image }
}

final class Card: NSObject {
    enum CardAction { case restore, show, share }

    // The card's hover buttons (§5.4): the centred icon row on done cards. The Open button
    // is gone (J03e r2: a click on the card opens the file with its default app), and so is
    // ⌘C (results reach the clipboard automatically). The Close button is a separate AppKit
    // view at the top-left corner — every card has it, also running and error ones, which
    // otherwise have no buttons.
    static let buttonActions: [CardAction] = [.restore, .show, .share]

    static let closeButtonTitle = "Close"

    static func title(for action: CardAction) -> String {
        switch action {
        case .restore: return "Restore original"
        case .show: return "Show in Finder"
        case .share: return "Share"
        }
    }

    static func symbol(for action: CardAction) -> String {
        switch action {
        case .restore: return "arrow.uturn.backward"
        case .show: return "folder"
        case .share: return "square.and.arrow.up"
        }
    }

    // The dump's buttons= field (and what hover shows): the ⓧ first on EVERY card — done,
    // running and error — then the action row on done cards only (no action buttons while
    // running or on error faces).
    var buttonTitles: [String] {
        let hoverActions = model.isError || model.isRunning ? [] : model.actions
        return [Card.closeButtonTitle] + hoverActions.map { Card.title(for: $0) }
    }

    // The action row for a result kind (J05): dropped PNGs have NO Restore — the original
    // was never changed, there is nothing to put back. PDFs likewise (§5.4). A skipped
    // re-drop (J06) only gets Show in Finder — there is no result to share.
    static func actions(for kind: ResultEvent.Kind) -> [CardAction] {
        switch kind {
        case .dropped, .pdf: return [.show, .share]
        case .skipped: return [.show]
        case .folder, .error: return Card.buttonActions
        }
    }

    var overlayText: String { model.overlayShown ? "shown" : "hidden" }

    var event: ResultEvent            // the running placeholder is replaced by the result (J03d r2)
    let panel: NSPanel
    let model: CardModel
    var status: String { model.status }
    var isDone: Bool { model.state == .done }          // J03d r2: running → done at the result
    private let hosting: CardHostingView<CardView>
    private unowned let owner: ResultCards
    private let dryOpen: Bool            // --debug-dry-open: log opens without opening (J03e r2)

    private(set) var hovered = false
    private var menuPaused = false            // the Share menu is open (J03b)
    private var sharePaused = false           // a share is running, until its delegate ends it
    private var hideAt: Date?                 // nil while any pause holds
    private var hideWork: DispatchWorkItem?
    private var cachedDragImage: NSImage?
    private(set) var buttonHandledClick = false   // a SwiftUI button consumed this mouse-up
    private let closeButton: CardCloseButton   // the ⓧ at the top-left corner (J03e)
    private var activeShareTarget: ShareTarget?   // the share share(with:) started, not yet finished (J03e)
    private var simulatedShareFinish = false   // `share-finish` ran: never activate anything for this card (J03e)

    // The running card's progress ring (J03d r2): an estimate by stage, scaled by the image's
    // pixel count — the tools report nothing. The ring creeps through the current stage's
    // span (an exponential approach, so it slows towards the stage's end), jumps forward when
    // a real stage transition arrives early, never goes backwards, and never reaches 100 %
    // before the result (the whole timeline stops at 0.95); the result completes it to 1.
    private var progressTimer: Timer?
    private var stageStartedAt = Date()
    private var progressSoFar: Double = 0
    private var pixelCount: Int?
    private var progressPlan = Card.progressPlan(pixels: nil)
    // The PDF pipeline's twin state (J06) — whichever pipeline owns the card, beginStage()
    // funnels both into the same ring.
    private var pdfPages: Int?
    private var compressPlan = Card.compressPlan(pages: nil)
    // The CURRENT stage's slice of the ring (start…end) and its creep speed; set by every
    // stage transition, read by the tick.
    private var stageSpan = (start: 0.0, end: 0.95, tau: 0.5)

    init(event: ResultEvent, config: Config, owner: ResultCards, running: Bool = false) {
        self.event = event
        self.owner = owner
        self.dryOpen = config.debugDryOpen
        let model = CardModel(
            fileName: event.fileName,
            isError: running ? false : event.kind == .error,
            status: event.status,
            restoreDisabled: running ? true : event.original == nil,
            thumbnail: Card.fillPicture(path: event.path),
            state: running ? .running : .done,
            actions: Card.actions(for: event.kind)
        )
        self.model = model
        // J06: a PDF's picture is its first page, rendered off the main thread (CGPDFDocument
        // via PDFThumbnail — ImageIO cannot read PDFs); the card shows the dark placeholder
        // until it lands. Skipped re-drop cards benefit too (they may be PDFs).
        if (event.path as NSString).pathExtension.lowercased() == "pdf" {
            Card.loadPDFThumbnail(into: model, path: event.path)
        }

        // Borderless + nonactivating: showing or clicking the card never activates Cloppy.
        // Nothing needs key focus any more (J03e r2: selection, ⌘C and Space/Quick Look are
        // gone), so this is a plain NSPanel that never becomes key.
        // The card is a fixed 196×148 — nothing ever resizes it (§5.4 "geometry never changes").
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: ResultCards.cardWidth, height: ResultCards.cardHeight),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false                 // rounded corners need a transparent window
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false     // Card owns the panel and closes it explicitly
        panel.sharingType = config.showInScreenshots ? .readOnly : .none   // hidden from screenshots
        self.panel = panel

        // The view observes the model only — no strong reference back to this Card, so
        // removing it from the stack (and panel.contentView = nil in close) frees everything.
        // The panel's content is a plain CONTAINER holding the SwiftUI hosting view and, as a
        // later sibling always on top of it, the ⓧ close button (J03e): NSHostingView manages
        // its own internal subviews and would bury a subview added to it — as a container
        // sibling the ⓧ stays above the SwiftUI content for drawing AND hit-testing.
        let container = NSView(
            frame: NSRect(x: 0, y: 0, width: ResultCards.cardWidth, height: ResultCards.cardHeight)
        )
        let hosting = CardHostingView(rootView: CardView(model: model))
        hosting.frame = NSRect(
            x: 0, y: 0, width: ResultCards.cardWidth, height: ResultCards.cardHeight
        )
        container.addSubview(hosting)
        panel.contentView = container
        self.hosting = hosting
        // The ⓧ (J03e): pinned to the card's top-left corner (8 pt in, ~18 pt) in the
        // container's bottom-left coordinates. Hidden until the pointer enters;
        // updateCloseButton() keeps it in step with the hover UI. Its frame is fixed, so
        // `close-click <i>` can aim a real event at it and the snapshot renders it wherever
        // the hover shows it.
        closeButton = CardCloseButton()
        closeButton.frame = NSRect(
            x: CardCloseButton.inset,
            y: ResultCards.cardHeight - CardCloseButton.inset - CardCloseButton.size,
            width: CardCloseButton.size,
            height: CardCloseButton.size
        )
        closeButton.isHidden = true
        closeButton.toolTip = Card.closeButtonTitle
        super.init()
        closeButton.onClose = { [weak self] in self?.performClose() }
        container.addSubview(closeButton)
        hosting.onHover = { [weak self] on in self?.setHovered(on) }
        hosting.card = self
        model.card = self
    }

    // The card's background picture: big enough to fill 196×148 pt sharply at the screen's
    // backing scale, still decoded at that size by ImageIO — never the full-size bitmap.
    // scaledToFill crops and centres (SwiftUI); a 3138×662 screenshot decodes to ~1400×296 px
    // on a 2× screen.
    private static func fillPicture(path: String) -> NSImage? {
        let scale = ResultCards.pointerScreen()?.backingScaleFactor ?? 2
        let url = URL(fileURLWithPath: path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat,
              width > 0, height > 0
        else { return nil }
        let fill = max(ResultCards.cardWidth / width, ResultCards.cardHeight / height) * scale
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height) * fill,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        // Points = pixels / backing scale, so SwiftUI draws it 1:1 at screen resolution.
        return NSImage(cgImage: image,
                       size: NSSize(width: CGFloat(image.width) / scale,
                                    height: CGFloat(image.height) / scale))
    }

    // A small rounded thumbnail as the drag image for the file drag-out (§5.4) — not the
    // default washed-out rectangle. Decoded on demand, ~112 px, kept for the card's life.
    func smallDragImage() -> NSImage {
        if let cachedDragImage { return cachedDragImage }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 112,
        ]
        let image: NSImage
        if let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: event.path) as CFURL, nil),
           let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            image = NSImage(cgImage: thumb, size: NSSize(width: thumb.width, height: thumb.height))
        } else {
            image = NSImage(size: NSSize(width: 56, height: 42))
        }
        cachedDragImage = image
        return image
    }

    // A PDF's first page as the card picture, off the main thread (§5.4: "PDF cards use
    // the first page as the picture"). The model is captured strongly — without the card it
    // is the only owner left, and it dies with the block; setThumbnail hops back to main.
    private static func loadPDFThumbnail(into model: CardModel, path: String) {
        let scale = ResultCards.pointerScreen()?.backingScaleFactor ?? 2
        DispatchQueue.global(qos: .userInitiated).async {
            let image = PDFThumbnail.firstPage(
                path: path,
                width: Int(ResultCards.cardWidth * scale),
                height: Int(ResultCards.cardHeight * scale),
                scale: scale
            )
            guard let image else { return }
            DispatchQueue.main.async { model.setThumbnail(image) }
        }
    }

    // The image's pixel count, for scaling the ring's stage estimates (J03d r2). The IHDR is
    // the first thing a PNG writer writes, so this usually works even while the file is still
    // being written; nil when nothing is decodable yet.
    private static func pixelCount(path: String) -> Int? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat,
              width > 0, height > 0
        else { return nil }
        return Int(width) * Int(height)
    }

    // One stage timeline for the ring (J03d r2): each stage owns a fraction of 0…0.95
    // (the ring never completes before the result), sized by the stage's expected duration —
    // pngquant/oxipng scale linearly with the pixel count (measured 2026-10-12:
    // 3420×2224 ≈ 7.61 Mpx → 0.94 s + 1.04 s; 3138×662 ≈ 2.08 Mpx → 0.19 s + 0.26 s), the
    // stability wait is usually skipped entirely (complete PNGs are handed over at once),
    // and the result write is a fixed short moment. tau is the exponential approach speed:
    // deliberately gradual (1.6× a stage's expected duration), so the ring keeps visibly
    // moving while a stage runs long and jumps forward at the real transition instead.
    private struct ProgressPlan<Stage: Hashable> {
        let starts: [Stage: Double]
        let ends: [Stage: Double]
        let taus: [Stage: TimeInterval]
    }

    private static func progressPlan(pixels: Int?) -> ProgressPlan<PNGOptimizer.Stage> {
        let px = Double(pixels ?? 2_500_000)
        let durations: [PNGOptimizer.Stage: TimeInterval] = [
            .waiting: 0.75,
            .pngquant: max(0.15, 1.25e-7 * px),
            .oxipng: max(0.15, 1.40e-7 * px),
            .writing: 0.35,
        ]
        return Card.makePlan(durations: durations,
                             stages: [PNGOptimizer.Stage.waiting, .pngquant, .oxipng, .writing])
    }

    // The PDF pipeline's plan (J06, §5.3 step 7: "its estimate based on the page count").
    // Measured 2026-10-14 on the four test PDFs: gs 0.4 s + ~1.5·√pages (paper 41 p ≈ 9.4 s,
    // thesis 128 p ≈ 1.5 s, manual 33 p ≈ 0.7 s, tng 17 p ≈ 0.5 s — the sqrt keeps the
    // 23 MB paper honest without letting page count alone dominate), render check
    // 0.2 s + 0.025 s/page, analysis under 0.35 s, the publish a fixed short moment.
    // Overshooting is the safe direction: the ring creeps within a stage and jumps at the
    // real transition, so a fast gs just completes early.
    private static func compressPlan(pages: Int?) -> ProgressPlan<PDFCompressor.Stage> {
        let pages = Double(pages ?? 64)
        let durations: [PDFCompressor.Stage: TimeInterval] = [
            .analysing: 0.35,
            .runningGS: 0.4 + 1.5 * pages.squareRoot(),
            .checking: 0.2 + 0.025 * pages,
            .writing: 0.35,
        ]
        return Card.makePlan(durations: durations,
                             stages: [PDFCompressor.Stage.analysing, .runningGS, .checking, .writing])
    }

    private static func makePlan<Stage: Hashable>(durations: [Stage: TimeInterval], stages: [Stage])
        -> ProgressPlan<Stage> {
        let total = durations.values.reduce(0, +)
        var starts: [Stage: Double] = [:]
        var ends: [Stage: Double] = [:]
        var taus: [Stage: TimeInterval] = [:]
        var start = 0.0
        for stage in stages {
            let span = durations[stage]! / total * 0.95
            starts[stage] = start
            ends[stage] = start + span
            taus[stage] = 1.6 * durations[stage]!
            start += span
        }
        return ProgressPlan(starts: starts, ends: ends, taus: taus)
    }

    // MARK: - the running card (J03d r2)

    // A stage transition from the watcher (waiting / retry) or the optimiser (pngquant,
    // oxipng, writing). The ring jumps forward to the new stage's start — never backwards —
    // and the picture / pixel count are re-tried: at accept time the file may have been too
    // fresh to decode anything (dark placeholder), but by pngquant it is complete.
    func setOptimiseStage(_ stage: PNGOptimizer.Stage) {
        guard model.isRunning else { return }
        if model.thumbnail == nil, let image = Card.fillPicture(path: event.path) {
            model.setThumbnail(image)
        }
        if pixelCount == nil, let pixels = Card.pixelCount(path: event.path) {
            pixelCount = pixels
            progressPlan = Card.progressPlan(pixels: pixels)
        }
        stageStartedAt = Date()
        beginStage(start: progressPlan.starts[stage] ?? 0,
                   end: progressPlan.ends[stage] ?? 0.95,
                   tau: max(0.05, progressPlan.taus[stage] ?? 0.5))
    }

    // The PDF pipeline's stage transitions (J06): analysing → gs → render check → writing.
    // The page count arrives with the first real transition and re-scales the plan once.
    func setCompressStage(_ stage: PDFCompressor.Stage, pages: Int) {
        guard model.isRunning else { return }
        if pdfPages == nil, pages > 0 {
            pdfPages = pages
            compressPlan = Card.compressPlan(pages: pages)
        }
        stageStartedAt = Date()
        beginStage(start: compressPlan.starts[stage] ?? 0,
                   end: compressPlan.ends[stage] ?? 0.95,
                   tau: max(0.05, compressPlan.taus[stage] ?? 0.5))
    }

    // Both pipelines land here: remember the new stage's slice, jump the ring forward to
    // its start — never backwards (max with progressSoFar).
    private func beginStage(start: Double, end: Double, tau: TimeInterval) {
        stageSpan = (start, end, tau)
        setProgress(max(progressSoFar, start))
    }

    // The optimisation finished (any outcome): the SAME card switches to the result — status
    // line, error face / restore state, a fresh picture of the finished file — the ring
    // completes, and only now does the 8 s auto-hide clock starts (hover pauses it as always).
    // An ERROR keeps the running card's picture: the file failed, and re-decoding it (a 50 MB
    // monster that just failed the size ceiling, say) can wedge the main thread for a long
    // time for an image the user will never see (audit A09).
    func finalize(with event: ResultEvent) {
        guard model.isRunning else { return }
        stopProgressClock()
        self.event = event                // Restore & co. read the real original from here on
        model.apply(event, thumbnail: event.kind == .error ? nil : Card.fillPicture(path: event.path))
        hideScheduleChanged()
    }

    private func startProgressClock() {
        stopProgressClock()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.progressTick() }
        RunLoop.main.add(timer, forMode: .common)
        progressTimer = timer
    }

    private func stopProgressClock() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    // Smooth movement within the current stage: an exponential approach to the stage's end
    // fraction — fast at first, gradually slowing — so a stage that outlasts its estimate
    // keeps the ring creeping towards its end until the real transition arrives.
    private func progressTick() {
        guard model.isRunning else { return }
        let elapsed = Date().timeIntervalSince(stageStartedAt)
        let start = stageSpan.start
        let end = stageSpan.end
        let tau = max(0.05, stageSpan.tau)
        let value = start + (end - start) * (1 - exp(-elapsed / tau))
        setProgress(min(max(value, progressSoFar), 0.95))
    }

    private func setProgress(_ value: Double) {
        progressSoFar = value
        model.setProgress(value)
    }

    // Shows the card. A running card (J03d r2) starts its progress ring instead of the
    // auto-hide clock — the 8 s countdown only begins when the result is shown, never while
    // optimising (§5.4).
    func orderIn() {
        panel.orderFrontRegardless()
        if model.isRunning {
            startProgressClock()
        } else {
            scheduleHide(after: ResultCards.autoHideAfter)
        }
    }

    // Tears the panel down. Safe to call twice (ResultCards also calls it on removal).
    // With the panel's content dropped and the card removed from the stack, nothing retains
    // the Card (the view observes CardModel, which only weakly points back) — panel, hosting
    // view, view, model and picture are all deallocated.
    func close() {
        cancelHide()
        stopProgressClock()
        panel.orderOut(nil)
        panel.contentView = nil
    }

    // MARK: - actions (the hover buttons and the debug channel both go through here)

    func perform(_ action: CardAction) {
        buttonHandledClick = true             // a button consumed this click (see the hosting view)
        switch action {
        case .restore: restoreOriginal()
        case .show: NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: event.path)])
        case .share: openShareMenu()
        }
    }

    // Click-to-open (§5.4, J03e r2 — the user's 2026-10-13 simplification): the card's file
    // with its DEFAULT app (Preview for PNG on this Mac today). `--debug-dry-open` (tests)
    // logs the line without opening anything.
    func openWithDefaultApp(dry: Bool) {
        Log.write("open \(event.path) with default app")
        guard !dry else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: event.path))
    }

    // "Restore original" (§5.4, J02b): folder cards hold the COPY in the optimized dir, so
    // restoring changes no file at all — the untouched original from the watched folder is
    // put on the pasteboard as the usual 4-type item, pointing at the original. J06 r2
    // (§5.7): the item carries com.lez.cloppy.restored, NOT the optimised marker — it is
    // not an optimised file.
    private func restoreOriginal() {
        guard !model.restoreDisabled, let original = event.original else { return }
        guard let data = FileManager.default.contents(atPath: original) else {
            setStatus("Restore failed: cannot read \(original)")
            Log.write("error \(event.path): restore failed: cannot read \(original)")
            return
        }
        guard PNGOptimizer.Pasteboard.writeItem(path: original, data: data, name: owner.pasteboardName,
                                                marker: PNGOptimizer.restoredTag)
        else {
            Log.write("error \(original): pasteboard write failed")
            return
        }
        Log.write("restored \(original) to the clipboard")
        setStatus("Restored original")
        model.disableRestore()
    }

    // A new status line (the card's geometry is fixed, so this only swaps the text).
    private func setStatus(_ text: String) {
        model.setStatus(text)
    }

    // MARK: clicks and drags (the hosting view delivers them; `click <i>` runs the same path)

    // A single click on a non-button area (user, 2026-10-13: click opens — Cloppy's Quick
    // Look offers no Markup, so the file goes straight to its default app instead). Running
    // and error cards ignore clicks; the hover buttons consume theirs first (see
    // buttonHandledClick), and a drag never counts as a click.
    func singleClick() {
        guard !model.isError, !model.isRunning else { return }
        openWithDefaultApp(dry: dryOpen)
    }

    // MARK: close (the ⓧ button, J03e)

    // The ⓧ's code path — also `action <i> close`. Removes the card through the normal path
    // (auto-hide's): the stack closes the gap. On a running card the optimisation itself
    // keeps going (the clipboard still gets the result) and no new card appears for it.
    func performClose() {
        Log.write("closed \(event.fileName)")
        owner.remove(self)
    }

    // The ⓧ is visible exactly while the hover UI is (J03e): while the pointer is over the
    // card — on every card, done, running and error. (No collapsed overlay any more, J03e
    // round 2 — a body click opens the file instead of hiding the hover UI.)
    private func updateCloseButton() {
        closeButton.isHidden = !hovered
    }

    // MARK: - share (J03b)

    // Resolves the Share menu (§5.4): exactly AirDrop, Mail, Blip, LocalSend — in this
    // order, with each service's own title and icon. LocalSend is no sharing service any
    // more (J02b round 2): its extension never delivered the file on this Mac, so the item
    // opens the card's file WITH LocalSend.app instead — title "LocalSend", LocalSend.app's
    // own icon, left out when the app is not installed. An unavailable service is left out
    // (logged once). (J03e: the ShareTarget is no longer associated with the service object —
    // the delegate is not always handed the same instance, which is what broke the hand-off.)
    private func availableShareMenuItems() -> [ShareMenuItem] {
        let offered = offeredSharingServices(for: URL(fileURLWithPath: event.path))
        var items: [ShareMenuItem] = []
        for target in ShareTarget.allCases {
            switch target {
            case .airDrop, .mail, .blip:
                if let service = target.service(offered: offered) {
                    items.append(ShareMenuItem(target: target, service: service,
                                               title: service.title, image: service.image,
                                               appURL: nil))
                } else {
                    ShareTarget.noteMissing(target.canonicalName)
                }
            case .localSend:
                if let appURL = target.localSendAppURL {
                    items.append(ShareMenuItem(target: target, service: nil,
                                               title: target.canonicalName,
                                               image: NSWorkspace.shared.icon(forFile: appURL.path),
                                               appURL: appURL))
                } else {
                    ShareTarget.noteMissing(target.canonicalName)
                }
            }
        }
        return items
    }

    // The Share button: its menu pops up at the click point. popUp(positioning:at:in:) only
    // returns after the menu closes, and the card's hide clock is paused for exactly that
    // long — a chosen share re-pauses it through the delegate until it finishes.
    private func openShareMenu() {
        guard let hosting = panel.contentView else { return }
        let menu = NSMenu()
        for item in availableShareMenuItems() {
            let menuItem = NSMenuItem(
                title: item.title, action: #selector(shareChosen(_:)), keyEquivalent: ""
            )
            menuItem.image = item.image
            menuItem.target = self
            menuItem.representedObject = item.target
            menu.addItem(menuItem)
        }
        let inWindow = panel.convertPoint(fromScreen: NSEvent.mouseLocation)
        setMenuPaused(true)
        defer { setMenuPaused(false) }
        _ = menu.popUp(positioning: nil, at: hosting.convert(inWindow, from: nil), in: hosting)
    }

    @objc private func shareChosen(_ menuItem: NSMenuItem) {
        guard let target = menuItem.representedObject as? ShareTarget else { return }
        share(with: target)
    }

    // Shares the card's file (its file URL) with one service — or, for LocalSend, opens it
    // with LocalSend.app (J02b round 2). The invisible share anchor, centred on the stack
    // screen, is the service's source window (J03c) — never the card's panel, whose corner
    // position put the AirDrop picker half off-screen; for the Blip extension Cloppy
    // activates itself (its sheet only comes forward for an active caller) and yields
    // activation to the Blip app (J03d). The anchor goes away again in didShareItems /
    // didFailToShareItems (or on its 10-minute safety timeout).
    // J03e: the active share's ShareTarget is remembered ON THE CARD right before perform —
    // the delegate's service object is not always the instance associated here, so
    // finishShare reads this first (that is the Blip hand-off fix).
    func share(with target: ShareTarget) {
        share(with: target, simulatedFinish: false)
    }

    // `share-finish <i> <service> [ok|cancel]` (J03e) runs this with simulatedFinish=true:
    // the bookkeeping only — delegate, hide pause, anchor, remembering the target, the share
    // log line — WITHOUT performing anything and without touching the live session (no
    // activate, no yield); the delegate callback is then invoked with a FRESH service
    // instance (see debugShareFinish below). LocalSend never takes this path (J02b round 2).
    private func share(with target: ShareTarget, simulatedFinish: Bool) {
        guard let item = availableShareMenuItems().first(where: { $0.target == target }) else { return }
        simulatedShareFinish = simulatedFinish   // this call's mode, before any dispatch
        if target == .localSend {
            guard let appURL = item.appURL else { return }
            openWithLocalSend(appURL: appURL, dry: dryOpen)
            return
        }
        guard let service = item.service else { return }
        service.delegate = self
        setSharePaused(true)                       // until didShareItems / didFailToShareItems
        owner.shareAnchor.begin(visibleFrame: owner.stackVisibleFrame())   // ordered in, centred
        if simulatedFinish {
            // finishShare must never activate anything (J03e)
        } else {
            if target.needsCallerActive {
                NSApp.activate()                   // their sheets need an active caller (J03b)
            }                                      // anchor never key: apps place their windows (J03d r2)
            yieldToHandOffApp(target)              // its app may take the focus (J03d)
        }
        activeShareTarget = target                 // what finishShare reads first (J03e)
        Log.write("share \(target.canonicalName) \(event.path)")
        guard !simulatedFinish else { return }     // no perform(): nothing shared, no UI
        service.perform(withItems: [URL(fileURLWithPath: event.path)])
    }

    // LocalSend (J02b round 2, PLAN.md §5.4): its share extension never delivers the file on
    // this Mac, so choosing it is no share at all — the card's file is opened WITH
    // LocalSend.app (which declares it opens any file), listing the screenshot ready to
    // send. Cloppy yields activation to a running LocalSend first (cooperative activation,
    // same log line as the Blip hand-off), then opens with activates = true. With
    // --debug-dry-open nothing is opened; the "would open" line replaces the open (tests).
    private func openWithLocalSend(appURL: URL, dry: Bool) {
        let bundleID = ShareTarget.localSendBundleID
        if dry {
            Log.write("share LocalSend: would open \(event.path) with \(bundleID)")
            return
        }
        yieldToRunningApp(named: "LocalSend", bundleID: bundleID)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([URL(fileURLWithPath: event.path)], withApplicationAt: appURL,
                                configuration: configuration) { _, error in
            if let error {
                Log.write("share LocalSend failed: \(error.localizedDescription)")
            } else {
                Log.write("share LocalSend: opened with \(bundleID)")
            }
        }
    }

    // MARK: - hand-off (Blip, J03d) and the LocalSend open (J02b round 2)
    //
    // Blip's extension shows nothing of its own beyond the system's "Loading items…" sheet
    // — it only hands the file to the Blip app, whose window Blip places wherever it wants
    // (not our business, PLAN.md §5.4). The hand-off needs that app to come to the front,
    // but Cloppy — freshly activated so the sheet appears — holds the focus and, without
    // yielding, blocks it (macOS cooperative activation). So: yield to the target app right
    // before performing and again when the extension finishes, and ~1 s later make sure the
    // app really came forward. LocalSend needs the same yield before its open (J02b round 2).
    // (J03e r2: the old FocusReturn that re-activated the user's previous app is gone —
    // nothing but these paths ever activates Cloppy now, and they hand the focus away on
    // purpose.)

    // Yields activation to an app's running instance, if there is one — a no-op unless
    // Cloppy happens to be the active app. yieldActivation(to:) is the current,
    // non-deprecated form of NSApp.yieldActivation(toApplicationWithBundleIdentifier:);
    // when the app is not running yet there is nothing to yield to. Never called on the
    // `share-finish` debug path (simulatedShareFinish keeps the test run from touching the
    // live session's activation at all); the `share-pick` path returns before it in dry mode.
    private func yieldToRunningApp(named name: String, bundleID: String) {
        guard !simulatedShareFinish else { return }   // debug path: no activation changes at all
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        else { return }
        NSApp.yieldActivation(to: app)
        Log.write("share \(name): yielded to \(bundleID)")
    }

    // Blip's hand-off yield: to the Blip app, right before performing and again when the
    // extension finishes.
    private func yieldToHandOffApp(_ target: ShareTarget) {
        guard let bundleID = target.handOffBundleID else { return }
        yieldToRunningApp(named: target.canonicalName, bundleID: bundleID)
    }

    // ~1 s after the extension finished, its app should be frontmost. If it is running but
    // never came forward while Cloppy still holds the focus (nothing to yield to at the
    // time, or the app missed its activation), activate it explicitly. The `share-finish`
    // debug path skips itself instead — the automated test must not activate other apps.
    private func scheduleHandOffActivationCheck(_ target: ShareTarget, after delay: TimeInterval = 1) {
        guard let bundleID = target.handOffBundleID else { return }
        guard !simulatedShareFinish else {
            Log.write("share \(target.canonicalName): activation check skipped (debug)")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
                  !app.isActive, NSApp.isActive else { return }
            app.activate()
            Log.write("share \(target.canonicalName): activated \(bundleID)")
        }
    }

    // The extension "failed" with a user cancel: Blip's extension cancels itself once its
    // app window is up (~1 s in, "The operation was cancelled."). With the target app there
    // to receive the file that is the hand-off itself, not an error. The `share-finish`
    // debug path assumes the app's presence — the simulation is exactly "the extension
    // cancelled after handing the file over", and tests must not launch or probe for the
    // app to make the outcome deterministic.
    private static func isHandOffCancel(
        _ error: Error, target: ShareTarget, assumeHandOff: Bool = false
    ) -> Bool {
        guard (error as NSError).code == NSUserCancelledError
            || error.localizedDescription == "The operation was cancelled."
        else { return false }
        guard let bundleID = target.handOffBundleID else { return false }
        if assumeHandOff { return true }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    // `share-menu <i>` (J03b): what the Share menu would contain, without opening or sharing.
    func logShareMenu(index: Int) {
        let titles = availableShareMenuItems().map { $0.title }
        Log.write("share-menu \(index) \(titles.isEmpty ? "(none)" : titles.joined(separator: ", "))")
    }

    // `share-anchor <i>` (J03c): the window a share from this card would anchor to — created,
    // positioned and ordered in exactly like a real share, then ordered out again. Nothing
    // is shared; the frame is what the automated check (C28) verifies.
    func logShareAnchor() {
        let anchor = owner.shareAnchor
        let visible = owner.stackVisibleFrame()
        anchor.begin(visibleFrame: visible)
        let line = "share-anchor frame=\(owner.rectText(anchor.window.frame))"
            + " visible=\(visible.map { owner.rectText($0) } ?? "0,0,0,0")"
        anchor.end()
        Log.write(line)
    }

    // `share-plan <i> <service>` (J03d): the steps a real share with this service would take
    // — activate, anchor key, yield to the target's app — or, for LocalSend, the open-with
    // app plan (J02b round 2), logged from the very ShareTarget properties share(with:)
    // acts on, without performing anything.
    func logSharePlan(service: String) {
        guard let target = ShareTarget(canonicalName: service) else {
            Log.write("share-plan: unknown service: \(service)")
            return
        }
        Log.write("share-plan \(target.canonicalName): \(target.sharePlan)")
    }

    // `share-finish <i> <service> [ok|cancel]` (J03e): share(with:)'s bookkeeping for that
    // service with NOTHING performed (no UI, no activation change), then the card's own
    // delegate callback — sharingService(_:didShareItems:) for ok, (_:didFailToShareItems:)
    // for cancel — invoked with a FRESHLY created NSSharingService instance for that service,
    // NOT the object the bookkeeping used: macOS is free to hand the delegate a different
    // instance than perform() was called on, and that is exactly the case that used to lose
    // the associated ShareTarget (the hand-off bug). LocalSend refuses (J02b round 2): it
    // shares nothing any more — its menu item opens the app, driven by `share-pick` instead.
    func debugShareFinish(service: String, ok: Bool) {
        guard let target = ShareTarget(canonicalName: service) else {
            Log.write("share-finish: unknown service: \(service)")
            return
        }
        guard target != .localSend else {
            Log.write("share-finish: LocalSend is not a sharing service (use share-pick)")
            return
        }
        guard availableShareMenuItems().contains(where: { $0.target == target && $0.service != nil })
        else {
            Log.write("share-finish: \(target.canonicalName) not available")
            return
        }
        share(with: target, simulatedFinish: true)     // bookkeeping only, no perform
        let url = URL(fileURLWithPath: event.path)
        guard let fresh = target.service(offered: offeredSharingServices(for: url)) else {
            Log.write("share-finish: \(target.canonicalName) service vanished")
            return
        }
        if ok {
            sharingService(fresh, didShareItems: [url])
        } else {
            sharingService(
                fresh,
                didFailToShareItems: [url],
                error: NSError(
                    domain: NSCocoaErrorDomain,
                    code: NSUserCancelledError,
                    userInfo: [NSLocalizedDescriptionKey: "The operation was cancelled."]
                )
            )
        }
    }

    // `share-pick <i> LocalSend` (J02b round 2): exactly the menu item's action — the same
    // openWithLocalSend path a real menu pick takes. LocalSend ONLY (the sharing services
    // would show real share UI) and only with --debug-dry-open (a real open would bring
    // LocalSend to the front of the user's session); other services are refused.
    func debugSharePick(service: String) {
        guard let target = ShareTarget(canonicalName: service) else {
            Log.write("share-pick: unknown service: \(service)")
            return
        }
        guard target == .localSend else {
            Log.write("share-pick: \(service) refused: only LocalSend (a share would show real UI)")
            return
        }
        guard dryOpen else {
            Log.write("share-pick: \(service) refused: needs --debug-dry-open")
            return
        }
        guard let appURL = target.localSendAppURL else {
            Log.write("share-pick: LocalSend not available")
            return
        }
        openWithLocalSend(appURL: appURL, dry: true)
    }

    // `click-real <i>` (J03e r2): a REAL-event single click — a synthetic mouse down + up
    // (clickCount 1) through the panel's sendEvent at the card's CENTRE, the exact hit-test
    // path a real click on the picture takes while the overlay is hidden (not hovered: no
    // button row to catch it — the command refuses to run hovered, where the centre is the
    // Show-in-Finder button, so tests can never open Finder by accident).
    func deliverDebugRealClick() {
        guard !model.overlayShown else {
            Log.write("click-real skipped: overlay shown (hover the card off first)")
            return
        }
        let location = NSPoint(x: ResultCards.cardWidth / 2, y: ResultCards.cardHeight / 2)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 0
            ) else { continue }
            panel.sendEvent(event)
        }
    }

    // `drag <i> <dx> <steps>` (J03d r2): a synthetic pointer drag through the panel's own
    // sendEvent — mouse down at a quiet spot on the card, `steps` drag events moving the
    // pointer dx points right in total, then mouse up. Since J03e every direction starts the
    // file drag-out, so the grab point is at the bottom-left, clear of the ⓧ at the top-left
    // corner, the centred button row and the bottom file-name pill. This is in-process, not
    // system input, so it is safe to run in tests; it goes through the same mouseDown /
    // mouseDragged / mouseUp path a real drag takes.
    func deliverDebugDrag(dx: CGFloat, steps: Int) {
        let grab = Card.quietSpot(in: hosting.bounds)
        var pointer = panel.convertPoint(toScreen: grab)
        let step = dx / CGFloat(steps)
        hosting.syntheticEvent = true
        defer { hosting.syntheticEvent = false }
        func send(_ type: NSEvent.EventType, screenX: CGFloat) {
            let location = NSPoint(x: screenX - panel.frame.origin.x,
                                   y: pointer.y - panel.frame.origin.y)
            guard let event = NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 0
            ) else { return }
            panel.sendEvent(event)
        }
        send(.leftMouseDown, screenX: pointer.x)
        for _ in 1...steps {
            pointer.x += step
            send(.leftMouseDragged, screenX: pointer.x)
        }
        send(.leftMouseUp, screenX: pointer.x)
        Log.write("drag-debug mode=\(hosting.lastDragMode) frame=\(owner.rectText(panel.frame))")
    }

    // `close-click <i>` (J03e): a REAL-event click on the ⓧ — a synthetic mouse down and up
    // through the panel's sendEvent, at the centre of the button's ACTUAL frame (not the
    // nominal constants), exactly the hit-test path a real click on the corner takes. The
    // button must be visible (hover the card first) — hidden views are not hit-testable,
    // which is half of what this proves.
    func deliverDebugCloseClick() {
        guard !closeButton.isHidden else {
            Log.write("close-click skipped: button hidden (hover the card first)")
            return
        }
        let frame = closeButton.convert(closeButton.bounds, to: nil)
        Log.write("close-click frame=\(owner.rectText(frame))")
        let location = NSPoint(x: frame.midX, y: frame.midY)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 0
            ) else { continue }
            panel.sendEvent(event)
        }
    }

    // A spot on the card's picture that no control covers in any hover state: bottom-left,
    // clear of the ⓧ (top-left), the centred action buttons and the bottom file-name pill.
    static func quietSpot(in bounds: NSRect) -> NSPoint {
        NSPoint(x: 10, y: 20)
    }

    // MARK: - hover + auto-hide

    // Auto-hide is paused by hover AND by an open Share menu or a running share (J03b) — all
    // through this one mechanism (the hover pause): paused cancels the hide clock, unpaused
    // restarts it at the full 8 s.
    private var hidePaused: Bool { hovered || menuPaused || sharePaused }

    // Called by the tracking area and by the debug "hover" command — identical path. Entering
    // shows the hover overlay, leaving hides it and re-arms the 8 s clock. The ⓧ follows
    // along (J03e).
    func setHovered(_ value: Bool) {
        guard value != hovered else { return }
        hovered = value
        // No hover overlay while running or on error: no button row, only the ring / the
        // message (J03d r2) — the ⓧ still shows (updateCloseButton).
        model.setOverlayShown(value && !model.isError && !model.isRunning)
        updateCloseButton()
        hideScheduleChanged()
    }

    func setMenuPaused(_ value: Bool) {
        guard value != menuPaused else { return }
        menuPaused = value
        hideScheduleChanged()
    }

    func setSharePaused(_ value: Bool) {
        guard value != sharePaused else { return }
        sharePaused = value
        hideScheduleChanged()
    }

    private func hideScheduleChanged() {
        if model.isRunning {
            cancelHide()   // J13 (audit B07): a RUNNING card never starts the hide clock —
                           // not on hover/menu/share changes, not ever; it starts at
                           // finalization (below), when the result is on the card.
        } else if hidePaused {
            cancelHide()                                   // never hides while paused
        } else {
            scheduleHide(after: ResultCards.autoHideAfter) // hides 8 s after the pause ended
        }
    }

    var hidesInText: String {
        if model.isRunning { return "running" }   // no hide clock until the result (J03d r2)
        if hidePaused { return "paused" }
        guard let hideAt else { return "paused" }
        return String(format: "%.1f", max(0, hideAt.timeIntervalSinceNow))
    }

    private func scheduleHide(after interval: TimeInterval) {
        guard !model.isRunning else { return }   // (audit B07) belt to the braces above
        cancelHide()
        hideAt = Date().addingTimeInterval(interval)
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.hidePaused, !self.model.isRunning else { return }
            self.owner.remove(self)
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: work)
    }

    private func cancelHide() {
        hideWork?.cancel()
        hideWork = nil
        hideAt = nil
    }

    // MARK: - drag description + snapshot

    // What a file drag-out provides (the `drag <i>` debug line).
    func dragItemProvider() -> NSItemProvider? {
        NSItemProvider(contentsOf: URL(fileURLWithPath: event.path))
    }

    // `drag-item <i>` (J05): the types the drag-out item's pasteboard writer provides — the
    // file URL plus Cloppy's marker type (see CardDragItem).
    func dragItemDescription() -> String {
        let types = CardDragItem.types.map(\.rawValue).joined(separator: ",")
        return "types=\(types) url=\(event.path)"
    }

    func dragDescription() -> String {
        let types = dragItemProvider()?.registeredTypeIdentifiers.joined(separator: ",") ?? ""
        return "types=\(types) url=\(event.path)"
    }

    // The card's pixels without any screen recording: cacheDisplay into a bitmap that matches
    // the window's backing scale (points × scale).
    func renderPNG() -> Data? {
        guard let view = panel.contentView, !view.bounds.isEmpty else { return nil }
        let rect = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        view.cacheDisplay(in: rect, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    // Used by the hosting view so a click that a hover button consumed does not also count
    // as a click on the card body (which would open the file, J03e r2).
    func clearButtonClick() { buttonHandledClick = false }
}

// The card's view: hover tracking area, plus the click / drag gestures.
//
// A single click on a non-button area opens the card's file with its default app (J03e r2;
// running and error cards ignore clicks, and only the first click of a burst opens). A drag
// in ANY direction is the file drag-out (J03e): NSDraggingSession with a small thumbnail
// image, with the Card as the dragging source. The old rightward card-move / drag-to-close
// gesture is gone — the screen edge stopped the pointer, so a card 16 pt from the right edge
// could never be dragged far enough (user: "still gets stuck at the edge"); the ⓧ close
// button replaces it. A pending single-click never fires after a drag, and clicks that a
// SwiftUI hover button consumed (perform() sets buttonHandledClick) do not open the file
// either. Every mouse event is forwarded to super first, so SwiftUI's own buttons keep
// working.
final class CardHostingView<Content: View>: NSHostingView<Content> {
    var onHover: ((Bool) -> Void)?
    weak var card: Card?
    var syntheticEvent = false              // an event from `drag <i> <dx> <steps>` — no real pointer behind it
    private(set) var lastDragMode = "none"  // the last decided drag outcome, for the debug log

    private enum DragMode { case none, pending, fileDrag }
    private var dragMode: DragMode = .none
    private var pressPoint: NSPoint = .zero   // where the press started, in window coordinates

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, trackingAreas.isEmpty else { return }
        addTrackingArea(NSTrackingArea(
            rect: .zero,    // .inVisibleRect pins the area to the card's bounds
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }

    override func mouseDown(with event: NSEvent) {
        card?.clearButtonClick()
        pressPoint = event.locationInWindow
        dragMode = .pending
        lastDragMode = "pending"
        super.mouseDown(with: event)
    }

    // The first movement beyond 4 pt decides: EVERY direction starts the file drag-out
    // (J03e) — the card itself never moves again.
    override func mouseDragged(with event: NSEvent) {
        if dragMode == .pending {
            let location = event.locationInWindow
            guard abs(location.x - pressPoint.x) > 4 || abs(location.y - pressPoint.y) > 4
            else {
                super.mouseDragged(with: event)
                return
            }
            dragMode = .fileDrag
            lastDragMode = "fileDrag"
            beginFileDrag(with: event)
            super.mouseDragged(with: event)
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        let mode = dragMode
        dragMode = .none
        super.mouseUp(with: event)                      // a hover button may fire here
        guard let card else { return }
        switch mode {
        case .pending where !card.buttonHandledClick && event.clickCount == 1:
            // no drag, no button, the first click of a burst: open the file with its
            // default app (J03e r2). Later clicks of a double/triple click (clickCount 2, 3,
            // …) don't open again — one open per click burst.
            card.singleClick()
        default:
            break
        }
    }

    // The file drag-out: a small thumbnail drags the card's file URL into Finder, Mail, …
    // The item is a CardDragItem (J05): the file URL plus Cloppy's marker type, so the
    // DragMonitor never shows the zone for Cloppy's own drags.
    private func beginFileDrag(with event: NSEvent) {
        guard let card else { return }
        if syntheticEvent {
            // A dragging session needs the real event stream behind it, which a synthetic
            // event has none of — the direction decision above is what the debug log records
            // (J03e: `drag <i> <dx> <steps>` checks the card never moves in any direction).
            return
        }
        let item = NSDraggingItem(pasteboardWriter: CardDragItem(path: card.event.path))
        let image = card.smallDragImage()
        item.setDraggingFrame(NSRect(origin: .zero, size: image.size), contents: image)
        beginDraggingSession(with: [item], event: event, source: card)
    }
}

// The card's drag-out pasteboard writer (J05): the file URL (and the path string) plus
// Cloppy's marker type com.lez.cloppy.optimised — exactly what the clipboard items carry —
// so dragging a card's file out can never make Cloppy's own drop zone appear (the
// DragMonitor ignores drags containing the marker, §5.5).
final class CardDragItem: NSObject, NSPasteboardWriting {
    static let types: [NSPasteboard.PasteboardType] = [
        .fileURL,
        .string,
        NSPasteboard.PasteboardType(PNGOptimizer.tag),
    ]

    let path: String

    init(path: String) {
        self.path = path
        super.init()
    }

    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        CardDragItem.types
    }

    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        switch type {
        case .fileURL: return URL(fileURLWithPath: path).absoluteString
        case .string: return path
        default: return "true"   // the marker type
        }
    }
}

// The hover ⓧ (J03e): a ~18 pt red circle with a white x and a thin dark edge, like a
// window's close button, so it reads on light and dark pictures alike (system red). A plain
// AppKit view added to the panel's content container AFTER the SwiftUI hosting view — a
// later sibling always draws (and hit-tests) above NSHostingView's internal layers, which
// would bury a subview added to the hosting view itself. Card keeps it in step with the
// hover UI (updateCloseButton). Clicking it closes the card through the normal removal
// path — on a running card too, whose optimisation keeps going.
final class CardCloseButton: NSView {
    static let size: CGFloat = 18
    static let inset: CGFloat = 8

    var onClose: (() -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        let circle = NSBezierPath(ovalIn: NSRect(
            x: 0.5, y: 0.5, width: bounds.width - 1, height: bounds.height - 1
        ))
        NSColor.systemRed.setFill()
        circle.fill()
        NSColor.black.withAlphaComponent(0.4).setStroke()   // thin dark edge — light pictures
        circle.lineWidth = 1
        circle.stroke()
        let x = NSBezierPath()                              // the white x, centred
        let reach = bounds.width * 0.2
        x.move(to: NSPoint(x: bounds.midX - reach, y: bounds.midY - reach))
        x.line(to: NSPoint(x: bounds.midX + reach, y: bounds.midY + reach))
        x.move(to: NSPoint(x: bounds.midX + reach, y: bounds.midY - reach))
        x.line(to: NSPoint(x: bounds.midX - reach, y: bounds.midY + reach))
        x.lineWidth = 1.8
        x.lineCapStyle = .round
        NSColor.white.setStroke()
        x.stroke()
    }

    // A button-like click: act on the up, only when it lands inside (a press that drags off
    // the ⓧ does nothing), and only on the next runloop tick — closing the card tears the
    // panel's content view down, which must not happen while this view is still busy
    // delivering the event.
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        DispatchQueue.main.async { [weak self] in self?.onClose?() }
    }
}

// MARK: - the card's face

private struct CardView: View {
    @ObservedObject var model: CardModel

    var body: some View {
        Group {
            if model.isError {
                errorFace
            } else if model.isRunning {
                runningFace                     // J03d r2: the ring while optimising
            } else {
                pictureFace
            }
        }
        // Fixed geometry: nothing about hovering or status ever changes it (§5.4).
        .frame(width: ResultCards.cardWidth, height: ResultCards.cardHeight)
        .clipShape(RoundedRectangle(cornerRadius: ResultCards.cornerRadius, style: .continuous))
        .overlay(border)
    }

    // 1 pt white @20 % — visible on light and dark pictures (the selection border is gone
    // with selection itself, J03e r2).
    private var border: some View {
        RoundedRectangle(cornerRadius: ResultCards.cornerRadius, style: .continuous)
            .strokeBorder(Color.white.opacity(0.2), lineWidth: 1)
    }

    // The file's picture as the background (scaled to fill: cropped, centred), with either
    // the rest content (size line over the bottom gradient) or, while the hover overlay is
    // shown, the dimmed HUD with the floating buttons and the file-name pill.
    private var pictureFace: some View {
        ZStack {
            picture
                .frame(width: ResultCards.cardWidth, height: ResultCards.cardHeight)
                .clipped()
            if model.overlayShown {
                hoverFace
            } else {
                restFace
            }
        }
    }

    // While optimising (J03d r2, §5.4): the picture — whatever ImageIO could decode so far,
    // else the neutral dark placeholder — dimmed, with a white ~34 pt progress ring centred
    // on it and "Optimising…" beneath. No hover buttons in this state.
    private var runningFace: some View {
        ZStack {
            picture
                .frame(width: ResultCards.cardWidth, height: ResultCards.cardHeight)
                .clipped()
            Color.black.opacity(0.45)
            VStack(spacing: 10) {
                ProgressRing(progress: model.progress)
                    .frame(width: 34, height: 34)
                Text("Optimising…")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 2)
            }
        }
    }

    @ViewBuilder private var picture: some View {
        if let image = model.thumbnail {
            Image(nsImage: image).resizable().scaledToFill()
        } else {
            Rectangle().fill(Color.black.opacity(0.75))
        }
    }

    // At rest: a solid dark caption band over the bottom of the card (J06 r2: white text
    // on the old bottom-only gradient was barely readable over light pictures — white PDF
    // pages, light screenshots) with the status line in white on it, an orange warning line
    // for flagged PDFs (§5.3 step 6), and a soft gradient fading the band's top into the
    // picture. PDF statuses are two lines ("23.3 → 17.3 MB" / "−26 % · 300 dpi") so nothing
    // wraps mid-phrase on the 196 pt card; the band's fixed 58 pt height keeps the dark
    // area — and the text — in the same place on every card, whatever the line count.
    private var restFace: some View {
        ZStack {
            LinearGradient(
                stops: [   // locations run bottom → top (startPoint .bottom): dark at the
                    .init(color: .black.opacity(0.85), location: 0),   // bottom edge,
                    .init(color: .black.opacity(0.45), location: 0.42),
                    .init(color: .black.opacity(0), location: 0.58),   // bare picture above
                ],
                startPoint: .bottom, endPoint: .top
            )
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                VStack(spacing: 2) {
                    Text(model.status)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 2)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10)
                    if let warning = model.warning {
                        Text(warning)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color.orange)
                            .shadow(color: .black.opacity(0.6), radius: 2)
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 58, alignment: .bottom)
                .background(
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.62), location: 0),
                            .init(color: .black.opacity(0.86), location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                )
            }
        }
    }

    // On hover: a plain black tint first, then the dark HUD material on top of it, the round
    // icon buttons floating centred, and the file name in a small pill at the bottom. The tint
    // guarantees a dark veil even where the material renders light — or not at all (snapshots'
    // cacheDisplay skips NSVisualEffectView entirely); the material adds its hardware blur on
    // the real screen (J03b QC #1).
    private var hoverFace: some View {
        ZStack {
            Color.black.opacity(0.45)
            CardHUDMaterial()
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    ForEach(model.actions, id: \.self) { action in
                        iconButton(action)
                    }
                }
                Spacer(minLength: 0)
                Text(model.fileName)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule(style: .continuous).fill(Color.white.opacity(0.18)))
                    .padding(.bottom, 10)
            }
        }
    }

    // A ~34 pt round icon button with the action's SF Symbol and tooltip; Restore stays
    // greyed out when there is nothing to restore.
    private func iconButton(_ action: Card.CardAction) -> some View {
        let disabled = action == .restore && model.restoreDisabled
        return Button(action: { model.perform(action) }) {
            Image(systemName: Card.symbol(for: action))
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.white.opacity(0.18)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(Card.title(for: action))
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }

    // Error card: same size, dark background, the technical message — no picture, no buttons.
    private var errorFace: some View {
        ZStack {
            Rectangle().fill(Color.black.opacity(0.85))
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.7), location: 0),
                    .init(color: .black.opacity(0), location: 0.55),
                ],
                startPoint: .bottom, endPoint: .top
            )
            Text(model.status)
                .font(.system(size: 11))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(6)
                .padding(12)
        }
    }
}

// The running card's progress ring (J03d r2): a faint full circle as the track, the filled
// arc from the top, smoothly animated between the model's ticks. The value is the estimate
// the card computes — never backwards, never 1.0 before the result.
private struct ProgressRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.25), lineWidth: 3)
            Circle()
                .trim(from: 0, to: max(0, min(1, progress)))
                .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(.linear(duration: 0.1), value: progress)
    }
}

// The hover veil: NSVisualEffectView in the same dark HUD configuration Clop uses (its
// FloatingResult "VisualEffectBlur") — .withinWindow blurs the picture behind it, so the
// dimming is a hardware blur rather than a flat scrim.
private struct CardHUDMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .withinWindow
        view.appearance = NSAppearance(named: .vibrantDark)
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

// MARK: - file drag-out source (the hosting view begins the session with the Card as source)

extension Card: NSDraggingSource {
    func draggingSession(
        _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }
}

// MARK: - sharing delegate (J03b)

extension Card: NSSharingServiceDelegate {
    // The invisible share anchor, centred on the stack screen, is the source window (J03c) —
    // never the card's panel. The service's UI (AirDrop's device picker, Mail's compose
    // window, the extensions' sheets) centres itself on it and so stays fully on screen,
    // with every button reachable, instead of hanging off the corner of the display.
    func sharingService(_ sharingService: NSSharingService,
                        sourceWindowForShareItems items: [Any],
                        sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>) -> NSWindow? {
        owner.shareAnchor.window
    }

    // The share item's source frame, for the share UI's transition: the same centred rect
    // as the anchor — mid-screen, not the card in the corner (J03c).
    func sharingService(_ sharingService: NSSharingService, sourceFrameOnScreenForShareItem item: Any) -> NSRect {
        owner.shareAnchor.sourceFrame
    }

    func sharingService(_ sharingService: NSSharingService, willShareItems items: [Any]) {
        setSharePaused(true)
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        finishShare(sharingService, error: nil)
    }

    func sharingService(_ sharingService: NSSharingService,
                        didFailToShareItems items: [Any], error: Error) {
        finishShare(sharingService, error: error)
    }

    // Both delegate ends go through here (J03d): unpause the card, hide the anchor, then
    // the Blip hand-off path — yield to the target app again, make sure it really came
    // forward, and never pull focus back (its app owns the focus now) — or today's path for
    // the system services (log the outcome; no focus return any more, J03e r2).
    // J03e: the ShareTarget comes from what the card REMEMBERS about the active share
    // (set in share(with:) right before perform) — the service object handed to this
    // delegate method is not always the instance the target was resolved for, and the old
    // associated-object lookup then came back nil, dumping every Blip share into the
    // system-service branch ("shared" / "failed" instead of "handed off"). Only when
    // nothing is remembered does the service's own title/identifier decide. LocalSend never
    // arrives here since J02b round 2 (opened as an app, no delegate).
    private func finishShare(_ sharingService: NSSharingService, error: Error?) {
        setSharePaused(false)
        owner.shareAnchor.end()                 // the share UI is gone — hide the anchor (J03c)
        let target = activeShareTarget ?? ShareTarget(matching: sharingService)
        activeShareTarget = nil
        let name = target?.canonicalName ?? sharingService.title
        guard let target else {
            logShareOutcome(name, error: error)
            return
        }
        if let bundleID = target.handOffBundleID {
            yieldToHandOffApp(target)           // the app may take the focus now (J03d)
            scheduleHandOffActivationCheck(target)
            if let failure = error {
                if Card.isHandOffCancel(failure, target: target, assumeHandOff: simulatedShareFinish) {
                    // Blip cancels its extension once its app window is up — that IS the
                    // hand-off, not an error (J03d).
                    Log.write("share \(name): handed off to \(bundleID)")
                } else {
                    Log.write("share \(name) failed: \(failure.localizedDescription)")
                }
            } else {
                logShareOutcome(name, error: nil)
                Log.write("share \(name): handed off to \(bundleID)")
            }
        } else {
            // AirDrop/Mail never activate Cloppy (only the hand-off services do), so there is
            // no focus to return — FocusReturn is gone with Quick Look (J03e r2).
            logShareOutcome(name, error: error)
        }
    }

    private func logShareOutcome(_ name: String, error: Error?) {
        if let error {
            Log.write("share \(name) failed: \(error.localizedDescription)")
        } else {
            Log.write("share \(name) shared")
        }
    }
}
