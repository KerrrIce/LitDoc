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
// centred on it (Restore original, Show in Finder, Share) plus a file-name pill. Single click
// collapses the overlay and selects the card; ⌘C copies, Space Quick-Looks, double-click opens
// Preview; a rightward drag moves the card (release far enough → slide off and close), any
// other drag direction drags the file out. Error cards: dark card, technical message, no
// buttons. Cards are shown by PNGOptimizer results (one per result log line) and driven by
// DebugCommands.swift, which runs the very same code paths as the UI.
// J03c: share UIs never anchor on a card — an invisible, centred ShareAnchor window
// (ShareServices.swift) is their source window instead, so pickers and sheets stay fully on
// screen on the stack's display (for Blip/LocalSend the anchor also becomes the key window);
// and a double-click opens Preview only on clickCount == 2, so a triple click does
// not open it twice.
// J03d: Blip/LocalSend are hand-off services — their extension only forwards the file to
// their own app, so Cloppy yields activation to that app (before performing and again when
// the extension finishes), never runs FocusReturn for them, and activates the app explicitly
// if it never came forward; AirDrop/Mail keep today's behaviour (see ShareTarget.handOffBundleID).

import AppKit
import Combine
import ImageIO
import QuickLookUI
import SwiftUI

// What one card shows. Built by PNGOptimizer right where it writes its result log line,
// so there is exactly one card per logged result.
struct ResultEvent {
    enum Kind { case folder, error }
    let kind: Kind
    let path: String        // the file the card is about (picture, drag-out, ⌘C, Show in Finder)
    let status: String      // the status line, exactly as the card shows it
    let backup: String?     // Restore writes these bytes back; nil = nothing to restore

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
    static let copiedStatusSeconds: TimeInterval = 1.5   // ⌘C: "Copied", then the old text (J03b)

    let pasteboardName: String?            // nil = the general pasteboard (Config --pasteboard)
    let shareAnchor: ShareAnchor            // J03c: every share UI anchors here, never a card

    private let config: Config
    private var cards: [Card] = []         // index 0 = oldest = top card (also the dump order)
    private weak var selectedCard: Card?   // the one selected card, if any (click + ⌘C, J03b)
    private weak var quickLookCard: Card?  // the card whose file Quick Look is showing
    private var quickLookPoll: Timer?      // QL has no close notification — watch isVisible
    private var stackScreenID: CGDirectDisplayID?   // the stack's screen; see currentStackScreen()
    private var screenParametersObserver: NSObjectProtocol?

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

    // PNGOptimizer.onResult delivers here (already on the main thread).
    func show(_ event: ResultEvent) {
        let card = Card(event: event, config: config, owner: self)
        cards.append(card)
        stackScreenID = ResultCards.screenID(of: ResultCards.pointerScreen())   // a new card anchors the stack
        card.orderIn()                     // show and start the hide clock
        while cards.count > ResultCards.maxCards {
            cards.removeFirst().close()    // a 6th card removes the oldest
        }
        layoutStack()
    }

    var count: Int { cards.count }

    func card(at index: Int) -> Card? {
        index >= 0 && index < cards.count ? cards[index] : nil
    }

    // A card closed itself (dragged off, auto-hide): drop it and close the gap.
    func remove(_ card: Card) {
        guard let index = cards.firstIndex(where: { $0 === card }) else { return }
        cards.remove(at: index)
        card.close()
        layoutStack()
    }

    // Clicking a card selects it (J03b): the previously selected card is deselected —
    // only one card is selected (and key) at a time.
    func cardRequestsSelection(_ card: Card) {
        if let current = selectedCard, current !== card {
            current.deselect()
        }
        selectedCard = card
    }

    func cardDeselecting(_ card: Card) {
        if selectedCard === card { selectedCard = nil }
    }

    // MARK: Quick Look (Space on a selected card, J03b round 2)

    // One QLPreviewPanel per app: toggle for the same card, switch files for another card.
    // While it shows a card's file that card's auto-hide is paused.
    @discardableResult
    func toggleQuickLook(for card: Card) -> Bool {
        if QuickLookController.shared.isVisible {
            if quickLookCard === card {
                closeQuickLook()
                return false
            }
            quickLookCard?.setPreviewPaused(false)   // switch the panel to the new card's file
        }
        card.setPreviewPaused(true)
        quickLookCard = card
        QuickLookController.shared.show(
            url: URL(fileURLWithPath: card.event.path),
            centredIn: stackVisibleFrame()      // the stack's screen, never the main display
        )
        startQuickLookPoll()
        return true
    }

    func closeQuickLook() {
        QuickLookController.shared.close()
        quickLookCard?.setPreviewPaused(false)
        quickLookCard = nil
        stopQuickLookPoll()
        FocusReturn.returnIfStillActive()      // back to the user's app (J03b QC #3)
    }

    // Quick Look also closes on its own (Esc inside the panel, the system); there is no
    // will-close notification, so while it is open a short poll watches the panel and ends
    // the card's pause as soon as it is gone.
    private func startQuickLookPoll() {
        stopQuickLookPoll()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, !QuickLookController.shared.isVisible else { return }
            self.quickLookCard?.setPreviewPaused(false)
            self.quickLookCard = nil
            self.stopQuickLookPoll()
            FocusReturn.returnIfStillActive()  // closed by Esc/the system — focus back too
        }
        RunLoop.main.add(timer, forMode: .common)
        quickLookPoll = timer
    }

    private func stopQuickLookPoll() {
        quickLookPoll?.invalidate()
        quickLookPoll = nil
    }

    // MARK: - layout — the one place that positions the stack (job J05 puts the drop zone
    // directly above it, so it must keep working through this method only).

    func layoutStack() {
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
    // NSScreen.main as fallback); every other re-layout — removal, gap closing, swipe
    // spring-back — keeps it, so the stack never hops displays just because the pointer
    // moved while a card auto-hid (J03b round 3). If that display is disconnected, the next
    // layout re-anchors to the pointer's screen (didChangeScreenParametersNotification calls
    // layoutStack immediately).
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

    // The screen the pointer is on, falling back to NSScreen.main — used when a new card
    // anchors the stack, and for the backing scale of its picture.
    static func pointerScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSPointInRect(mouse, $0.frame) } ?? NSScreen.main
    }

    // Display IDs survive NSScreen instances being recreated across queries.
    private static func screenID(of screen: NSScreen?) -> CGDirectDisplayID? {
        guard let screen else { return nil }
        return (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
            .uint32Value
    }

    // MARK: - debug channel commands (DebugCommands.swift hands these over)

    func handle(_ command: String) {
        let parts = command.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        switch parts.first {
        case "dump":
            dump()
        case "snapshot" where parts.count == 2:
            snapshot(to: parts[1])
        case "select" where parts.count == 2:
            guard let card = card(at: parts[1], command: command) else { break }
            card.select()                      // the selection half of a click on the card body
        case "click" where parts.count == 2:
            guard let card = card(at: parts[1], command: command) else { break }
            card.singleClick()                 // exactly the code path of a click on the body
        case "doubleclick" where parts.count == 3 && parts[2] == "dry":
            // dry only: tests must never open Preview (the real path is the double-click)
            guard let card = card(at: parts[1], command: command) else { break }
            card.openInPreview(dry: true)
        case "keys" where parts.count == 3 || parts.count == 4:
            guard let card = card(at: parts[1], command: command) else { break }
            if parts.count == 4 {              // `keys <i> space dry`: log, show nothing
                guard parts[2] == "space", parts[3] == "dry" else {
                    Log.write("debug: unknown key: \(parts[2..<4].joined(separator: " "))")
                    break
                }
                card.logQuickLook()
                break
            }
            guard let key = DebugKey(parts[2]) else {
                Log.write("debug: unknown key: \(parts[2])")
                break
            }
            card.deliverDebugKeyEvent(key)
        case "swipe" where parts.count == 3, "share-menu" where parts.count == 2:
            guard let card = card(at: parts[1], command: command) else { break }
            if parts[0] == "swipe" {
                guard let dx = Double(parts[2]) else {
                    Log.write("debug: unknown swipe translation: \(parts[2])")
                    break
                }
                card.handleSwipe(translation: CGFloat(dx))
            } else {
                card.logShareMenu(index: Int(parts[1]) ?? 0)
            }
        case "action" where parts.count == 3, "action" where parts.count == 4 && parts[3] == "dry",
             "hover" where parts.count == 3, "drag" where parts.count == 2:
            guard let card = card(at: parts[1], command: command) else { break }
            if parts[0] == "action", parts.count == 4 {   // `action <i> open dry`: log only (J03c)
                guard parts[2] == "open" else {
                    Log.write("debug: unknown verb: \(parts[2]) dry")
                    break
                }
                card.openWithDefaultApp(dry: true)
                break
            }
            handleCardCommand(card, index: Int(parts[1]) ?? 0, verb: parts.count > 2 ? parts[2] : nil)
        case "share-anchor" where parts.count == 2:
            guard let card = card(at: parts[1], command: command) else { break }
            card.logShareAnchor()
        case "share-plan" where parts.count == 3:
            guard let card = card(at: parts[1], command: command) else { break }
            card.logSharePlan(service: parts[2])
        case "clicks" where parts.count == 3 || (parts.count == 4 && parts[3] == "dry"):
            // n down/up pairs with clickCount 1…n through the real mouseUp path (J03c);
            // `dry` routes the double-click's Preview open to log-only, like `doubleclick … dry`
            guard let card = card(at: parts[1], command: command) else { break }
            guard let count = Int(parts[2]), (1...10).contains(count) else {
                Log.write("debug: unknown click count: \(parts[2])")
                break
            }
            card.deliverDebugClicks(count: count, dry: parts.count == 4)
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
        case "copy": card.perform(.copy)            // alias of the ⌘C path
        case "open": card.openWithDefaultApp(dry: false)   // the Open button's path
        case "show": card.perform(.show)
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
    private func dump() {
        let visibleText = currentStackScreen().map { rectText($0.visibleFrame) } ?? "0,0,0,0"
        for (index, card) in cards.enumerated() {
            let frame = card.panel.frame
            let kind = card.event.kind == .error ? "error" : "folder"
            let sharing = card.panel.sharingType == .readOnly ? "readOnly" : "none"
            let line = "card \(index) kind=\(kind)"
                + " file=\(card.event.fileName)"
                + " status=\"\(card.status)\""
                + " frame=\(rectText(frame))"
                + " visible=\(visibleText)"
                + " sharing=\(sharing)"
                + " level=\(card.panel.level.rawValue)"
                + " hovered=\(card.hovered)"
                + " hidesIn=\(card.hidesInText)"
                + " overlay=\(card.overlayText)"
                + " buttons=\(card.buttonTitles.joined(separator: "|"))"
                + " selected=\(card.isSelected)"
                + " key=\(card.panel.isKeyWindow)"
            Log.write(line)
        }
        Log.write("cards \(cards.count)")
    }

    // Renders each card's view into <folder>/card-<index>.png — bitmapImageRepForCachingDisplay
    // + cacheDisplay, so no screen recording permission is needed (job J03). The cards render
    // whatever state they are in (rest / hover overlay shown / collapsed), so a snapshot set
    // taken between `hover <i> on` and `click <i>` shows all three looks (J03b round 2).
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

// Hands focus back after Cloppy activated itself (Quick Look — J03b QC #3; the AirDrop/Mail
// shares keep the call as today, J03d): the app that was frontmost just before the
// activation is remembered, and when the panel/sheet is done focus is returned to it — but
// only if Cloppy is still the active app, so a user who switched away meanwhile keeps
// whatever they switched to. The hand-off services (Blip, LocalSend) never use this — their
// app takes the focus over (J03d).
enum FocusReturn {
    private static var previousApp: NSRunningApplication?

    // Call right before NSApp.activate(); Cloppy itself as frontmost leaves nothing to return.
    static func rememberFrontmost() {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        previousApp = front
    }

    // Returns focus if Cloppy still owns it; logs once per successful return.
    static func returnIfStillActive() {
        guard let app = previousApp else { return }
        previousApp = nil
        guard NSApp.isActive else { return }   // the user already moved on — leave focus alone
        app.activate()
        Log.write("focus returned to \(app.bundleIdentifier ?? "unknown")")
    }
}

// The app's single Quick Look panel (§5.4, J03b round 2). Cloppy is an accessory app that is
// never active, so showing the panel activates the app (remembering the frontmost app first —
// focus goes back to it when the panel closes, see FocusReturn). The panel itself takes key
// focus from the card, which ends the selection; Space inside the panel closes it, as does
// our toggle while it is open. Since J03c round 2 it opens centred on the stack screen's
// visible frame (not wherever the system puts panels by default — the user's Quick Look used
// to appear on the built-in display while the cards were on an external one).
final class QuickLookController: NSObject, QLPreviewPanelDataSource {
    static let shared = QuickLookController()
    private var url: URL?
    private var panel: QLPreviewPanel?          // created once, then kept (never just to poll)
    private var centringFrame: NSRect?          // the stack screen's visible frame while shown
    private var didResizeObserver: NSObjectProtocol?

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    deinit {
        if let didResizeObserver {
            NotificationCenter.default.removeObserver(didResizeObserver)
        }
    }

    func show(url newURL: URL, centredIn visible: NSRect?) {
        guard let panel = self.panel ?? QLPreviewPanel.shared() else { return }
        self.panel = panel
        centringFrame = visible
        if didResizeObserver == nil {
            // Loading the file can resize the panel after it appears; re-centre it on the
            // stack screen then. windowDidResize only — a panel the user dragged stays put.
            didResizeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification, object: panel, queue: .main
            ) { [weak self] _ in self?.centrePanel() }
        }
        url = newURL
        panel.dataSource = self
        panel.reloadData()
        FocusReturn.rememberFrontmost()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        centrePanel()
    }

    func close() {
        panel?.orderOut(nil)
    }

    // The frame the panel would get on this screen without showing anything (`keys <i> space
    // dry` logs it): its own size — the shared panel is created if needed, which does NOT
    // show it — centred on the visible frame, exactly like show(centredIn:) places it.
    static func dryFrame(visible: NSRect?) -> NSRect? {
        guard let visible,
              let panel = QuickLookController.shared.panel ?? QLPreviewPanel.shared()
        else { return nil }
        let size = panel.frame.size
        return NSRect(
            x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
            width: size.width, height: size.height
        )
    }

    private func centrePanel() {
        guard let panel, let centringFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(
            x: centringFrame.midX - size.width / 2, y: centringFrame.midY - size.height / 2
        ))
    }

    // MARK: QLPreviewPanelDataSource

    func numberOfPreviewItems(in panel: QLPreviewPanel) -> Int { 1 }

    func previewPanel(_ panel: QLPreviewPanel, previewItemAt index: Int) -> QLPreviewItem {
        // QLPreviewPanel.dataSource is unsafe_unretained; this controller is a singleton, so
        // it always outlives the panel's reference.
        (url ?? URL(fileURLWithPath: "/")) as NSURL
    }
}

// `keys <i> <spec>` (J03b): spec is "-"-separated modifiers plus one character — "cmd-c",
// "cmd-x", "c", … — or the word "space"; anything else is an unknown key.
fileprivate struct DebugKey {
    let characters: String
    let flags: NSEvent.ModifierFlags
    let keyCode: UInt16

    init?(_ spec: String) {
        let lowered = spec.lowercased()
        if lowered == "space" {
            characters = " "
            flags = []
            keyCode = 49
            return
        }
        let parts = lowered.split(separator: "-").map(String.init)
        guard let last = parts.last, last.count == 1, let character = last.first else { return nil }
        var flags: NSEvent.ModifierFlags = []
        for modifier in parts.dropLast() {
            switch modifier {
            case "cmd": flags.insert(.command)
            case "shift": flags.insert(.shift)
            case "opt", "alt": flags.insert(.option)
            case "ctrl": flags.insert(.control)
            default: return nil
            }
        }
        characters = String(character)
        self.flags = flags
        keyCode = Self.keyCodes[character] ?? 0
    }

    private static let keyCodes: [Character: UInt16] = ["a": 0, "z": 6, "x": 7, "c": 8, "v": 9]
}

// MARK: - one card

// What the SwiftUI view observes. Deliberately holds NO strong reference back to Card:
// Card owns panel → hosting view → CardView → this model, so a model→card strong link would
// keep a closed card (with its picture) alive forever. Only ResultCards' array keeps cards
// alive while they are shown; the weak card pointer is non-nil exactly until then.
final class CardModel: ObservableObject {
    enum OverlayState { case hidden, shown, collapsed }   // rest / hover buttons / clicked-clean

    let fileName: String
    let isError: Bool
    let thumbnail: NSImage?
    @Published private(set) var status: String
    @Published private(set) var restoreDisabled: Bool
    @Published private(set) var selected = false     // click + ⌘C (J03b)
    @Published private(set) var overlay: OverlayState = .hidden
    fileprivate weak var card: Card?     // set by Card right after init

    init(fileName: String, isError: Bool, status: String, restoreDisabled: Bool, thumbnail: NSImage?) {
        self.fileName = fileName
        self.isError = isError
        self.status = status
        self.restoreDisabled = restoreDisabled
        self.thumbnail = thumbnail
    }

    // The buttons go back through the card (no-op once it is gone).
    func perform(_ action: Card.CardAction) { card?.perform(action) }

    fileprivate func setStatus(_ text: String) { status = text }
    fileprivate func disableRestore() { restoreDisabled = true }
    fileprivate func setSelected(_ value: Bool) { selected = value }
    fileprivate func setOverlay(_ state: OverlayState) { overlay = state }
}

final class Card: NSObject {
    enum CardAction { case restore, copy, open, show, share }

    // The card's hover buttons (§5.4), one source for the SwiftUI buttons and the dump's
    // buttons= field. Copy is not a button (click + ⌘C instead); .copy stays as the action
    // behind ⌘C and the `action <i> copy` alias. Open (J03c round 2) runs the card's file
    // with its default app; the double-click keeps naming Preview explicitly. There is no
    // Close button — cards close by dragging right or auto-hide.
    static let buttonActions: [CardAction] = [.restore, .open, .show, .share]

    static func title(for action: CardAction) -> String {
        switch action {
        case .restore: return "Restore original"
        case .copy: return "Copy"
        case .open: return "Open"
        case .show: return "Show in Finder"
        case .share: return "Share"
        }
    }

    static func symbol(for action: CardAction) -> String {
        switch action {
        case .restore: return "arrow.uturn.backward"
        case .copy: return "doc.on.doc"
        case .open: return "arrow.up.forward.app"
        case .show: return "folder"
        case .share: return "square.and.arrow.up"
        }
    }

    var buttonTitles: [String] {
        (model.isError ? [] : Card.buttonActions).map { Card.title(for: $0) }
    }

    var overlayText: String {
        switch model.overlay {
        case .hidden: return "hidden"
        case .shown: return "shown"
        case .collapsed: return "collapsed"
        }
    }

    let event: ResultEvent
    let panel: CardPanel
    let model: CardModel
    var status: String { model.status }
    var isSelected: Bool { model.selected }
    private let hosting: CardHostingView<CardView>
    private unowned let owner: ResultCards

    private(set) var hovered = false
    private var menuPaused = false            // the Share menu is open (J03b)
    private var sharePaused = false           // a share is running, until its delegate ends it
    private var previewPaused = false         // Quick Look is showing this card's file
    private var hideAt: Date?                 // nil while any pause holds
    private var hideWork: DispatchWorkItem?
    private var statusRevertWork: DispatchWorkItem?
    private var resignKeyObserver: NSObjectProtocol?
    private var dragOriginX: CGFloat = 0      // where the card-move drag started
    private var cachedDragImage: NSImage?
    private(set) var buttonHandledClick = false   // a SwiftUI button consumed this mouse-up
    private var debugClicksAreDry = false      // `clicks <i> <n> dry`: log Preview, don't open
    private static var shareTargetAssociationKey: UInt8 = 0

    init(event: ResultEvent, config: Config, owner: ResultCards) {
        self.event = event
        self.owner = owner
        let model = CardModel(
            fileName: event.fileName,
            isError: event.kind == .error,
            status: event.status,
            restoreDisabled: event.backup == nil,
            thumbnail: Card.fillPicture(path: event.path)
        )
        self.model = model

        // Borderless + nonactivating: showing or clicking the card never activates Cloppy.
        // CardPanel (J03b) additionally allows the panel to become the key window, which is
        // what makes click + ⌘C / Space work while the frontmost app stays frontmost.
        // The card is a fixed 196×148 — nothing ever resizes it (§5.4 "geometry never changes").
        let panel = CardPanel(
            contentRect: NSRect(x: 0, y: 0, width: ResultCards.cardWidth, height: ResultCards.cardHeight),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false                 // rounded corners need a transparent window
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false     // Card owns the panel and closes it explicitly
        panel.sharingType = config.showInScreenshots ? .readOnly : .none   // hidden from screenshots
        self.panel = panel

        // The view observes the model only — no strong reference back to this Card, so
        // removing it from the stack (and panel.contentView = nil in close) frees everything.
        let hosting = CardHostingView(rootView: CardView(model: model))
        panel.contentView = hosting
        self.hosting = hosting
        super.init()
        hosting.onHover = { [weak self] on in self?.setHovered(on) }
        hosting.card = self
        model.card = self
        panel.onCopyKeyEquivalent = { [weak self] in self?.copyKeyEquivalent() ?? false }
        panel.onSpaceKeyEquivalent = { [weak self] in self?.spacePressed() ?? false }
        // The selection ends as soon as the panel stops being key (another card was selected,
        // Quick Look or another window took focus, the card hid) — didResignKeyNotification.
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in self?.panelDidResignKey() }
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

    // Shows the card and starts the auto-hide clock.
    func orderIn() {
        panel.orderFrontRegardless()
        scheduleHide(after: ResultCards.autoHideAfter)
    }

    // Tears the panel down. Safe to call twice (ResultCards also calls it on removal).
    // With the panel's content dropped and the card removed from the stack, nothing retains
    // the Card (the view observes CardModel, which only weakly points back) — panel, hosting
    // view, view, model and picture are all deallocated.
    func close() {
        cancelHide()
        statusRevertWork?.cancel()
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
        panel.orderOut(nil)
        panel.contentView = nil
    }

    deinit {
        if let resignKeyObserver { NotificationCenter.default.removeObserver(resignKeyObserver) }
    }

    // MARK: - actions (the hover buttons and the debug channel both go through here)

    func perform(_ action: CardAction) {
        buttonHandledClick = true             // a button consumed this click (see the hosting view)
        switch action {
        case .restore: restoreOriginal()
        case .copy: performCopy()
        case .open: openWithDefaultApp(dry: false)
        case .show: NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: event.path)])
        case .share: openShareMenu()
        }
    }

    // "Open" (§5.4, J03c round 2): the card's file with its default app (Preview for PNG on
    // this Mac today) — the double-click stays "open in Preview" explicitly. `action <i>
    // open dry` logs the line without opening anything.
    func openWithDefaultApp(dry: Bool) {
        Log.write("open \(event.path) with default app")
        guard !dry else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: event.path))
    }

    // "Restore original" (§5.4): the backup's bytes go back into the same inode, the optimised
    // tag stays so the file is never re-optimised, and the restored file lands on the pasteboard.
    private func restoreOriginal() {
        guard !model.restoreDisabled, let backup = event.backup else { return }
        if let failure = PNGOptimizer.restoreOriginal(path: event.path, backup: backup) {
            setStatus("Restore failed: \(failure)")
            Log.write("error \(event.path): restore failed: \(failure)")
            return
        }
        setStatus("Restored original")
        model.disableRestore()
        putFileOnPasteboard()
    }

    // Copy (and the pasteboard half of Restore): the card's file as the usual 4-type item.
    private func putFileOnPasteboard() {
        guard let data = FileManager.default.contents(atPath: event.path) else {
            Log.write("error \(event.path): cannot read file for pasteboard")
            return
        }
        if !PNGOptimizer.Pasteboard.writeItem(path: event.path, data: data, name: owner.pasteboardName) {
            Log.write("error \(event.path): pasteboard write failed")
        }
    }

    // ⌘C on a selected card (J03b): the file on the pasteboard, then a brief "Copied" status.
    // `action <i> copy` runs this same path.
    private func performCopy() {
        putFileOnPasteboard()
        flashStatus("Copied", revertAfter: ResultCards.copiedStatusSeconds)
    }

    // ⌘C (panel.sendEvent → here): only a selected, non-error card's file is copied.
    private func copyKeyEquivalent() -> Bool {
        guard model.selected, !model.isError else { return false }
        performCopy()
        return true
    }

    // Space (panel.sendEvent → here): Quick Look on a selected card; the panel (or Space
    // inside it) closes it again.
    private func spacePressed() -> Bool {
        guard model.selected, !model.isError else { return false }
        owner.toggleQuickLook(for: self)
        return true
    }

    // A new status line (the card's geometry is fixed, so this only swaps the text).
    private func setStatus(_ text: String) {
        model.setStatus(text)
    }

    // Shows <text> for a moment, then the previous status again — unless something else
    // changed it meanwhile (e.g. a Restore landing inside the window).
    private func flashStatus(_ text: String, revertAfter: TimeInterval) {
        statusRevertWork?.cancel()
        let previous = status
        setStatus(text)
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.status == text else { return }
            self.setStatus(previous)
        }
        statusRevertWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + revertAfter, execute: work)
    }

    // MARK: - selection (click + ⌘C, J03b)

    // The selection half of a click: the card becomes the only selected one and its panel
    // takes key focus — without activating Cloppy, so the frontmost app stays frontmost.
    func select() {
        guard !model.isError else { return }          // error cards: no actions, no selection
        owner.cardRequestsSelection(self)
        model.setSelected(true)
        panel.makeKey()
    }

    func deselect() {
        owner.cardDeselecting(self)
        model.setSelected(false)
    }

    fileprivate func panelDidResignKey() {
        if model.selected { deselect() }
    }

    // MARK: clicks and drags (the hosting view delivers them; `click <i>` runs the same path)

    // Single click on a non-button area: collapse the hover overlay (no dimming, no buttons,
    // the whole picture visible) until the pointer leaves the card and enters again — and
    // select the card.
    func singleClick() {
        if model.overlay == .shown { model.setOverlay(.collapsed) }
        select()
    }

    // Double click: open the file in Preview (§5.4). Only the 2nd click itself — a 3rd or
    // 4th click (clickCount 3, 4, …) is just another click, not another Preview open (J03c:
    // a triple click used to open Preview twice). During `clicks <i> <n> dry` the open is
    // log-only, like `doubleclick <i> dry`.
    func doubleClick() {
        guard !model.isError else { return }
        openInPreview(dry: debugClicksAreDry)
    }

    // `doubleclick <i> dry` logs without opening; the real path is the double-click.
    func openInPreview(dry: Bool) {
        let app = "/System/Applications/Preview.app"
        Log.write("open \(event.path) with \(app)")
        guard !dry else { return }
        NSWorkspace.shared.open(
            [URL(fileURLWithPath: event.path)],
            withApplicationAt: URL(fileURLWithPath: app),
            configuration: NSWorkspace.OpenConfiguration()
        )
    }

    // `keys <i> space dry` (J03b): logs without showing anything; since J03c round 2 the
    // line also carries the frame the panel would get — centred on the stack screen, like
    // the share anchor — and that screen's visible frame, so the placement is checkable
    // without ever opening Quick Look. The real path is Space on the selected card.
    func logQuickLook() {
        let visible = owner.stackVisibleFrame()
        let frame = QuickLookController.dryFrame(visible: visible)
            ?? NSRect(x: 0, y: 0, width: 0, height: 0)
        Log.write("quicklook \(event.path) frame=\(owner.rectText(frame))"
            + " visible=\(visible.map { owner.rectText($0) } ?? "0,0,0,0")")
    }

    // MARK: drag right to close (the hosting view drives this; `swipe <i> <dx>` feeds it)

    func beginCardDrag() {
        dragOriginX = panel.frame.origin.x
    }

    // The card follows the pointer horizontally — rightward only (§5.4).
    func updateCardDrag(dx: CGFloat) {
        let origin = panel.frame.origin
        panel.setFrameOrigin(NSPoint(x: dragOriginX + max(0, dx), y: origin.y))
    }

    // Release: past 40 % of the card width, or dragged fully past the screen's right edge →
    // slide off and close (the same removal path as auto-hide; the stack closes the gap).
    // Anything else springs back to where it started.
    func endCardDrag() {
        let dx = panel.frame.origin.x - dragOriginX
        let edge = owner.stackVisibleFrame()?.maxX ?? .greatestFiniteMagnitude
        if dx > ResultCards.cardWidth * 0.4 || panel.frame.minX >= edge {
            slideOffAndClose()
        } else {
            springBack()
        }
    }

    private func slideOffAndClose() {
        let visible = owner.stackVisibleFrame() ?? panel.frame
        var frame = panel.frame
        frame.origin.x = visible.maxX + ResultCards.gap
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.25
            panel.animator().setFrame(frame, display: true)
        }, completionHandler: { [weak self] in
            guard let self else { return }
            self.owner.remove(self)
        })
    }

    private func springBack() {
        var frame = panel.frame
        frame.origin.x = dragOriginX
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            panel.animator().setFrame(frame, display: true)
        })
    }

    // `swipe <i> <dx>` (J03b round 2): the drag-to-close handler fed a rightward translation
    // of dx points plus a release — 30 springs back, 120 slides off and closes.
    func handleSwipe(translation: CGFloat) {
        beginCardDrag()
        updateCardDrag(dx: translation)
        endCardDrag()
    }

    // MARK: - share (J03b)

    // Resolves the Share menu (§5.4): exactly AirDrop, Mail, Blip, LocalSend — in this order,
    // with each service's own title and icon. An unavailable service is left out (logged once).
    private func availableShareServices() -> [(target: ShareTarget, service: NSSharingService)] {
        let offered = offeredSharingServices(for: URL(fileURLWithPath: event.path))
        var resolved: [(target: ShareTarget, service: NSSharingService)] = []
        for target in ShareTarget.allCases {
            if let service = target.service(offered: offered) {
                objc_setAssociatedObject(
                    service, &Card.shareTargetAssociationKey, target, .OBJC_ASSOCIATION_RETAIN
                )
                resolved.append((target: target, service: service))
            } else {
                ShareTarget.noteMissing(target.canonicalName)
            }
        }
        return resolved
    }

    // The Share button: its menu pops up at the click point. popUp(positioning:at:in:) only
    // returns after the menu closes, and the card's hide clock is paused for exactly that
    // long — a chosen share re-pauses it through the delegate until it finishes.
    private func openShareMenu() {
        guard let hosting = panel.contentView else { return }
        let menu = NSMenu()
        for item in availableShareServices() {
            let menuItem = NSMenuItem(
                title: item.service.title, action: #selector(shareChosen(_:)), keyEquivalent: ""
            )
            menuItem.image = item.service.image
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

    // Shares the card's file (its file URL) with one service. The invisible share anchor,
    // centred on the stack screen, is the service's source window (J03c) — never the card's
    // panel, whose corner position put the AirDrop picker half off-screen; for the two
    // third-party extensions Cloppy activates itself (their sheets only come forward for an
    // active caller) and yields activation to their app (J03d). The anchor goes away again
    // in didShareItems / didFailToShareItems (or on its 10-minute safety timeout).
    func share(with target: ShareTarget) {
        guard let service = availableShareServices().first(where: { $0.target == target })?.service
        else { return }
        service.delegate = self
        setSharePaused(true)                       // until didShareItems / didFailToShareItems
        owner.shareAnchor.begin(visibleFrame: owner.stackVisibleFrame())   // ordered in, centred
        if target.needsCallerActive {
            NSApp.activate()                       // their sheets need an active caller (J03b)
            owner.shareAnchor.makeKey()            // sheets follow the key window (J03c r2)
        }
        yieldToHandOffApp(target)                  // its app may take the focus (J03d) — no
        Log.write("share \(target.canonicalName) \(event.path)")   // FocusReturn after: it keeps it
        service.perform(withItems: [URL(fileURLWithPath: event.path)])
    }

    // MARK: - hand-off services (J03d)
    //
    // Blip's and LocalSend's extensions show nothing of their own beyond the system's
    // "Loading items…" sheet — they only hand the file to their app, whose window that app
    // places wherever it wants (not our business, PLAN.md §5.4). The hand-off needs that app
    // to come to the front, but Cloppy — freshly activated so the sheet appears — holds the
    // focus and, without yielding, blocks it (macOS cooperative activation); FocusReturn then
    // immediately re-activated the user's previous app on top. So: yield to the target app
    // right before performing and again when the extension finishes, never return focus for
    // these two services, and ~1 s later make sure the app really came forward.

    // Yields activation to the target app's running instance, if there is one.
    // yieldActivation(to:) is the current, non-deprecated form of
    // NSApp.yieldActivation(toApplicationWithBundleIdentifier:); when the app is not running
    // yet there is nothing to yield to — the extension launches it, and the delayed check
    // below activates it explicitly if it still never came forward.
    private func yieldToHandOffApp(_ target: ShareTarget) {
        guard let bundleID = target.handOffBundleID,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        else { return }
        NSApp.yieldActivation(to: app)
    }

    // ~1 s after the extension finished, its app should be frontmost. If it is running but
    // never came forward while Cloppy still holds the focus (nothing to yield to at the
    // time, or the app missed its activation), activate it explicitly.
    private func scheduleHandOffActivationCheck(_ target: ShareTarget, after delay: TimeInterval = 1) {
        guard let bundleID = target.handOffBundleID else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
                  !app.isActive, NSApp.isActive else { return }
            app.activate()
            Log.write("share \(target.canonicalName): activated \(bundleID)")
        }
    }

    // The extension "failed" with a user cancel: Blip's extension cancels itself once its
    // app window is up (~1 s in, "The operation was cancelled."). With the target app there
    // to receive the file that is the hand-off itself, not an error.
    private static func isHandOffCancel(_ error: Error, target: ShareTarget) -> Bool {
        guard (error as NSError).code == NSUserCancelledError
            || error.localizedDescription == "The operation was cancelled."
        else { return false }
        guard let bundleID = target.handOffBundleID else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    // `share-menu <i>` (J03b): what the Share menu would contain, without opening or sharing.
    func logShareMenu(index: Int) {
        let titles = availableShareServices().map { $0.service.title }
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
    // — activate, anchor key, yield to the target's app, focus return — logged from the very
    // ShareTarget properties share(with:) acts on, without performing anything.
    func logSharePlan(service: String) {
        guard let target = ShareTarget(canonicalName: service) else {
            Log.write("share-plan: unknown service: \(service)")
            return
        }
        Log.write("share-plan \(target.canonicalName): \(target.sharePlan)")
    }

    // `clicks <i> <n> [dry]` (J03c): n mouse down/up pairs with clickCount 1…n, delivered
    // straight into the hosting view's own mouseDown/mouseUp — the same path real clicks
    // take — at a quiet spot away from the hover buttons, without moving the pointer. With
    // `dry` the double-click's Preview open only logs; without it, Preview really opens (the
    // real path — tests always pass `dry`).
    func deliverDebugClicks(count: Int, dry: Bool) {
        debugClicksAreDry = dry
        defer { debugClicksAreDry = false }
        let location = NSPoint(x: 10, y: hosting.bounds.height - 10)   // picture area, no button
        for clickNumber in 1...count {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type,
                    location: location,
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber,
                    context: nil,
                    eventNumber: 0,
                    clickCount: clickNumber,
                    pressure: 0
                ) else { continue }
                if type == .leftMouseDown {
                    hosting.mouseDown(with: event)
                } else {
                    hosting.mouseUp(with: event)
                }
            }
        }
    }

    // MARK: - hover + auto-hide

    // Auto-hide is paused by hover AND by an open Share menu, a running share or Quick Look
    // (J03b) — all through this one mechanism (the hover pause): paused cancels the hide
    // clock, unpaused restarts it at the full 8 s.
    private var hidePaused: Bool { hovered || menuPaused || sharePaused || previewPaused }

    // Called by the tracking area and by the debug "hover" command — identical path. Entering
    // always shows the hover overlay again (a collapsed overlay only survives while the
    // pointer stays); leaving hides it and re-arms the 8 s clock.
    func setHovered(_ value: Bool) {
        guard value != hovered else { return }
        hovered = value
        model.setOverlay(value && !model.isError ? .shown : .hidden)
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

    func setPreviewPaused(_ value: Bool) {
        guard value != previewPaused else { return }
        previewPaused = value
        hideScheduleChanged()
    }

    private func hideScheduleChanged() {
        if hidePaused {
            cancelHide()                                   // never hides while paused
        } else {
            scheduleHide(after: ResultCards.autoHideAfter) // hides 8 s after the pause ended
        }
    }

    var hidesInText: String {
        if hidePaused { return "paused" }
        guard let hideAt else { return "paused" }
        return String(format: "%.1f", max(0, hideAt.timeIntervalSinceNow))
    }

    private func scheduleHide(after interval: TimeInterval) {
        cancelHide()
        hideAt = Date().addingTimeInterval(interval)
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.hidePaused else { return }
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

    // `keys <i> <spec>` (J03b): a real NSEvent through the panel's sendEvent — the same path a
    // real keypress takes once the card is key. Selects first if needed (a click on the body).
    fileprivate func deliverDebugKeyEvent(_ key: DebugKey) {
        if !model.selected { select() }
        guard let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: key.flags,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber,
            context: nil,
            characters: key.characters,
            charactersIgnoringModifiers: key.characters,
            isARepeat: false,
            keyCode: key.keyCode
        ) else { return }
        panel.sendEvent(event)
    }

    // Used by the hosting view so a click that a hover button consumed does not also count as
    // a click on the card body (collapse + select).
    func clearButtonClick() { buttonHandledClick = false }
}

// The card's window (J03b): borderless + nonactivating as before, but it can become the key
// window (plain borderless NSWindow refuses) — that is what makes click + ⌘C / Space work
// without activating Cloppy. Key equivalents are handled here because Cloppy has no main
// menu: ⌘C copies the selected card's file and Space toggles Quick Look; every other key is
// quietly ignored (nothing in a card can consume a keypress, and a beep per stray key would
// be noise).
final class CardPanel: NSPanel {
    var onCopyKeyEquivalent: (() -> Bool)?
    var onSpaceKeyEquivalent: (() -> Bool)?

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let characters = event.charactersIgnoringModifiers ?? ""
            if flags == .command, characters.lowercased() == "c", onCopyKeyEquivalent?() == true {
                return                                   // copied
            }
            if flags.isEmpty, characters == " ", onSpaceKeyEquivalent?() == true {
                return                                   // Quick Look toggled
            }
            return                                       // any other key: ignored
        }
        super.sendEvent(event)
    }
}

// The card's view: hover tracking area, plus the click / double-click / drag gestures.
//
// Drags are decided by their first movement (§5.4): mostly horizontal and rightward → the
// card itself moves right with the pointer (release far enough → slides off and closes);
// any other direction → the file drag-out (NSDraggingSession with a small thumbnail image,
// with the Card as the dragging source). A pending single-click never fires after a drag.
// Clicks that a SwiftUI hover button consumed (perform() sets buttonHandledClick) do not
// collapse/select the card either. Every mouse event is forwarded to super first, so
// SwiftUI's own buttons keep working.
final class CardHostingView<Content: View>: NSHostingView<Content> {
    var onHover: ((Bool) -> Void)?
    weak var card: Card?

    private enum DragMode { case none, pending, cardMove, fileDrag }
    private var dragMode: DragMode = .none
    private var pressPoint: NSPoint = .zero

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
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if dragMode == .pending {
            let location = event.locationInWindow
            let delta = NSPoint(x: location.x - pressPoint.x, y: location.y - pressPoint.y)
            guard abs(delta.x) > 4 || abs(delta.y) > 4 else {
                super.mouseDragged(with: event)
                return
            }
            if delta.x > 0 && abs(delta.x) > abs(delta.y) {
                dragMode = .cardMove                    // rightward: the card follows
                card?.beginCardDrag()
            } else {
                dragMode = .fileDrag                    // any other direction: the file goes
                beginFileDrag(with: event)
                super.mouseDragged(with: event)
                return
            }
        }
        if dragMode == .cardMove {
            card?.updateCardDrag(dx: event.locationInWindow.x - pressPoint.x)
            return    // the card's window itself moves; SwiftUI needs no drag
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        let mode = dragMode
        dragMode = .none
        super.mouseUp(with: event)                      // a hover button may fire here
        guard let card else { return }
        switch mode {
        case .cardMove:
            card.endCardDrag()
        case .pending where !card.buttonHandledClick:   // no drag, no button: a card click
            if event.clickCount == 2 {              // exactly the 2nd click: Preview opens once
                card.doubleClick()                  // (a 3rd/4th click is another single click,
            } else {                                // never a second Preview — J03c bug 2)
                card.singleClick()
            }
        default:
            break
        }
    }

    // The file drag-out: a small thumbnail drags the card's file URL into Finder, Mail, …
    private func beginFileDrag(with event: NSEvent) {
        guard let card else { return }
        let item = NSDraggingItem(pasteboardWriter: NSURL(fileURLWithPath: card.event.path))
        let image = card.smallDragImage()
        item.setDraggingFrame(NSRect(origin: .zero, size: image.size), contents: image)
        beginDraggingSession(with: [item], event: event, source: card)
    }
}

// MARK: - the card's face

private struct CardView: View {
    @ObservedObject var model: CardModel

    var body: some View {
        Group {
            if model.isError {
                errorFace
            } else {
                pictureFace
            }
        }
        // Fixed geometry: nothing about hovering, selecting or status ever changes it (§5.4).
        .frame(width: ResultCards.cardWidth, height: ResultCards.cardHeight)
        .clipShape(RoundedRectangle(cornerRadius: ResultCards.cornerRadius, style: .continuous))
        .overlay(border)
    }

    // 1 pt white @20 % at rest, 2 pt accent while selected (visible on light and dark
    // pictures; controlAccentColor follows the system accent and adapts to light/dark mode).
    @ViewBuilder private var border: some View {
        if model.selected {
            RoundedRectangle(cornerRadius: ResultCards.cornerRadius, style: .continuous)
                .strokeBorder(Color(nsColor: .controlAccentColor), lineWidth: 2)
        } else {
            RoundedRectangle(cornerRadius: ResultCards.cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.2), lineWidth: 1)
        }
    }

    // The file's picture as the background (scaled to fill: cropped, centred), with either
    // the rest content (size line over the bottom gradient) or, while the hover overlay is
    // shown, the dimmed HUD with the floating buttons and the file-name pill.
    private var pictureFace: some View {
        ZStack {
            picture
                .frame(width: ResultCards.cardWidth, height: ResultCards.cardHeight)
                .clipped()
            if model.overlay == .shown {
                hoverFace
            } else {
                restFace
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

    // At rest: a dark bottom gradient with the size line in white. ~70 % black at the bottom
    // edge, fading to 0 at ~55 % of the card height, so the text line sits on ~70–45 % black
    // even over a busy light screenshot (J03b QC #2); the text keeps its shadow.
    private var restFace: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.7), location: 0),
                    .init(color: .black.opacity(0), location: 0.55),
                ],
                startPoint: .bottom, endPoint: .top
            )
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Text(model.status)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
            }
            .frame(maxWidth: .infinity)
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
                    ForEach(Card.buttonActions, id: \.self) { action in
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
    // either the hand-off path — yield to the target app again, make sure it really came
    // forward, and never pull focus back (its app owns the focus now) — or today's path for
    // the system services (log the outcome, focus back if Cloppy still has it, J03b QC #3).
    private func finishShare(_ sharingService: NSSharingService, error: Error?) {
        setSharePaused(false)
        owner.shareAnchor.end()                 // the share UI is gone — hide the anchor (J03c)
        let name = shareTargetName(of: sharingService)
        guard let target = objc_getAssociatedObject(
            sharingService, &Card.shareTargetAssociationKey) as? ShareTarget
        else {
            logShareOutcome(name, error: error)
            FocusReturn.returnIfStillActive()
            return
        }
        if let bundleID = target.handOffBundleID {
            yieldToHandOffApp(target)           // the app may take the focus now (J03d)
            scheduleHandOffActivationCheck(target)
            if let failure = error {
                if Card.isHandOffCancel(failure, target: target) {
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
            // no FocusReturn for hand-off services: their app keeps the focus (J03d)
        } else {
            logShareOutcome(name, error: error)
            FocusReturn.returnIfStillActive()
        }
    }

    private func logShareOutcome(_ name: String, error: Error?) {
        if let error {
            Log.write("share \(name) failed: \(error.localizedDescription)")
        } else {
            Log.write("share \(name) shared")
        }
    }

    private func shareTargetName(of service: NSSharingService) -> String {
        (objc_getAssociatedObject(service, &Card.shareTargetAssociationKey) as? ShareTarget)?.canonicalName
            ?? service.title
    }
}
