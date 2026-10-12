// Floating result cards (PLAN.md §5.4): one borderless, non-activating NSPanel per result,
// with SwiftUI content in an NSHostingView. The stack sits in the bottom-right corner of the
// screen the mouse is on — newest at the bottom, at most 5, 8 pt gaps, 16 pt from the edges —
// and every card auto-hides 8 s after it appears, pausing while the pointer is over it
// (and, since J03b, while a Share menu is open or a share is running).
// Card actions (J03b): Share (AirDrop, Mail, Blip, LocalSend) and click-to-select + ⌘C to copy
// the card's file — the Copy button is gone. Error cards keep their technical message and a
// lone Close button, and "Already optimal" cards keep the greyed-out Restore.
// Cards are shown by PNGOptimizer results (one per "optimised" / "already optimal" / "error"
// log line) and driven by DebugCommands.swift, which runs the very same code paths as the UI.

import AppKit
import Combine
import ImageIO
import SwiftUI

// What one card shows. Built by PNGOptimizer right where it writes its result log line,
// so there is exactly one card per logged result.
struct ResultEvent {
    enum Kind { case folder, error }
    let kind: Kind
    let path: String        // the file the card is about (thumbnail, drag, Copy, Show in Finder)
    let status: String      // the status line, exactly as the card shows it
    let backup: String?     // Restore writes these bytes back; nil = nothing to restore

    var fileName: String { (path as NSString).lastPathComponent }
}

// Owns the stack: creates cards, lays them out, evicts and removes them. Main thread only.
final class ResultCards {
    static let cardWidth: CGFloat = 340
    static let edgeMargin: CGFloat = 16    // distance from the screen's right and bottom edges
    static let gap: CGFloat = 8            // between two stacked cards
    static let maxCards = 5                // a 6th card removes the oldest
    static let autoHideAfter: TimeInterval = 8
    static let copiedStatusSeconds: TimeInterval = 1.5   // ⌘C: "Copied", then the old text (J03b)

    let pasteboardName: String?            // nil = the general pasteboard (Config --pasteboard)

    private let config: Config
    private var cards: [Card] = []         // index 0 = oldest = top card (also the dump order)
    private weak var selectedCard: Card?   // the one selected card, if any (click + ⌘C, J03b)

    init(config: Config) {
        self.config = config
        self.pasteboardName = config.pasteboardName
    }

    // PNGOptimizer.onResult delivers here (already on the main thread).
    func show(_ event: ResultEvent) {
        let card = Card(event: event, config: config, owner: self)
        cards.append(card)
        card.orderIn()                     // size, show and start the hide clock
        while cards.count > ResultCards.maxCards {
            cards.removeFirst().close()    // a 6th card removes the oldest
        }
        layoutStack()
    }

    var count: Int { cards.count }

    func card(at index: Int) -> Card? {
        index >= 0 && index < cards.count ? cards[index] : nil
    }

    // A card closed itself (Close button, auto-hide): drop it and close the gap.
    func remove(_ card: Card) {
        guard let index = cards.firstIndex(where: { $0 === card }) else { return }
        cards.remove(at: index)
        card.close()
        layoutStack()
    }

    // Clicking a card body selects it (J03b): the previously selected card is deselected —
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

    // MARK: - layout — the one place that positions the stack (job J05 puts the drop zone
    // directly above it, so it must keep working through this method only).

    func layoutStack() {
        guard let visible = ResultCards.anchorScreen()?.visibleFrame else { return }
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

    // The screen the mouse pointer is on, falling back to NSScreen.main (PLAN.md §5.4) —
    // also the screen whose backing scale sizes card thumbnails.
    static func anchorScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSPointInRect(mouse, $0.frame) } ?? NSScreen.main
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
            card.select()                      // exactly the code path of a click on the body
        case "keys" where parts.count == 3:
            guard let card = card(at: parts[1], command: command) else { break }
            guard let key = DebugKey(parts[2]) else {
                Log.write("debug: unknown key: \(parts[2])")
                break
            }
            card.deliverDebugKeyEvent(key)
        case "share-menu" where parts.count == 2:
            guard let index = Int(parts[1]), let card = card(at: index) else {
                Log.write("debug: no card \(parts[1]) for: \(command)")
                break
            }
            card.logShareMenu(index: index)
        case "action" where parts.count == 3, "hover" where parts.count == 3, "drag" where parts.count == 2:
            guard let card = card(at: parts[1], command: command) else { break }
            handleCardCommand(card, index: Int(parts[1]) ?? 0, verb: parts.count > 2 ? parts[2] : nil)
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
        case "copy": card.perform(.copy)
        case "show": card.perform(.show)
        case "close": card.perform(.close)
        case "on": card.setHovered(true)            // exactly the code path of the tracking area
        case "off": card.setHovered(false)
        case nil:
            Log.write("drag \(index) \(card.dragDescription())")
        default:
            Log.write("debug: unknown verb: \(verb ?? "")")
        }
    }

    // One line per visible card, top to bottom, then the count (tests/J03.sh parses this).
    private func dump() {
        let visibleText = ResultCards.anchorScreen().map { rectText($0.visibleFrame) } ?? "0,0,0,0"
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
                + " buttons=\(card.buttonTitles.joined(separator: "|"))"
                + " selected=\(card.isSelected)"
                + " key=\(card.panel.isKeyWindow)"
            Log.write(line)
        }
        Log.write("cards \(cards.count)")
    }

    // Renders each card's view into <folder>/card-<index>.png — bitmapImageRepForCachingDisplay
    // + cacheDisplay, so no screen recording permission is needed (job J03).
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

    private func rectText(_ rect: NSRect) -> String {
        "\(Int(rect.minX.rounded())),\(Int(rect.minY.rounded())),"
            + "\(Int(rect.width.rounded())),\(Int(rect.height.rounded()))"
    }
}

// `keys <i> <spec>` (J03b): spec is "-"-separated modifiers plus one character — "cmd-c",
// "cmd-x", "c", … — enough for the ⌘C tests; anything else is an unknown key.
fileprivate struct DebugKey {
    let characters: String
    let flags: NSEvent.ModifierFlags
    let keyCode: UInt16

    init?(_ spec: String) {
        let parts = spec.lowercased().split(separator: "-").map(String.init)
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
// keep a closed card (with its thumbnail) alive forever. Only ResultCards' array keeps cards
// alive while they are shown; the weak card pointer is non-nil exactly until then.
final class CardModel: ObservableObject {
    let fileName: String
    let isError: Bool
    let thumbnail: NSImage?
    @Published private(set) var status: String
    @Published private(set) var restoreDisabled: Bool
    @Published private(set) var selected = false     // click + ⌘C (J03b)
    fileprivate weak var card: Card?     // set by Card right after init

    init(fileName: String, isError: Bool, status: String, restoreDisabled: Bool, thumbnail: NSImage?) {
        self.fileName = fileName
        self.isError = isError
        self.status = status
        self.restoreDisabled = restoreDisabled
        self.thumbnail = thumbnail
    }

    // The buttons and the drag go back through the card (no-op once it is gone).
    func perform(_ action: Card.CardAction) { card?.perform(action) }
    func selectCard() { card?.select() }               // a click on the card body (J03b)
    func dragItemProvider() -> NSItemProvider? { card?.dragItemProvider() }

    fileprivate func setStatus(_ text: String) { status = text }
    fileprivate func disableRestore() { restoreDisabled = true }
    fileprivate func setSelected(_ value: Bool) { selected = value }
}

final class Card: NSObject {
    enum CardAction { case restore, copy, show, share, close }

    // The card's button row (§5.4), one source for the SwiftUI buttons and the dump's buttons=
    // field. Copy is no longer a button (click + ⌘C instead, J03b); .copy stays as the action
    // behind ⌘C and the `action <i> copy` alias.
    static let buttonActions: [CardAction] = [.restore, .show, .share, .close]

    static func title(for action: CardAction) -> String {
        switch action {
        case .restore: return "Restore original"
        case .copy: return "Copy"
        case .show: return "Show in Finder"
        case .share: return "Share"
        case .close: return "Close"
        }
    }

    var buttonTitles: [String] {
        (model.isError ? [CardAction.close] : Card.buttonActions).map { Card.title(for: $0) }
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
    private var hideAt: Date?                 // nil while hovered / menu / share paused
    private var hideWork: DispatchWorkItem?
    private var statusRevertWork: DispatchWorkItem?
    private var resignKeyObserver: NSObjectProtocol?
    private static var shareTargetAssociationKey: UInt8 = 0

    init(event: ResultEvent, config: Config, owner: ResultCards) {
        self.event = event
        self.owner = owner
        let model = CardModel(
            fileName: event.fileName,
            isError: event.kind == .error,
            status: event.status,
            restoreDisabled: event.backup == nil,
            thumbnail: Card.downsampledThumbnail(path: event.path)
        )
        self.model = model

        // Borderless + nonactivating: showing or clicking the card never activates Cloppy.
        // CardPanel (J03b) additionally allows the panel to become the key window, which is
        // what makes click + ⌘C work while the frontmost app stays frontmost.
        let panel = CardPanel(
            contentRect: NSRect(x: 0, y: 0, width: ResultCards.cardWidth, height: 80),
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
        model.card = self
        panel.onCopyKeyEquivalent = { [weak self] in self?.copyKeyEquivalent() ?? false }
        // The selection ends as soon as the panel stops being key (another card was selected,
        // the user clicked elsewhere, the card hid) — NSWindow.didResignKeyNotification.
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in self?.panelDidResignKey() }
    }

    // A ~64 pt × backing-scale thumbnail (≈128 px on a 2× screen), decoded at that size by
    // ImageIO — a visible card must not hold the decoded 3138×662 screenshot bitmap. The
    // drag-out is unaffected: it provides the file URL, not this image.
    private static func downsampledThumbnail(path: String) -> NSImage? {
        let scale = ResultCards.anchorScreen()?.backingScaleFactor ?? 2
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 64.0 * scale,
        ]
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    // Sizes the panel to its content, shows it and starts the auto-hide clock.
    func orderIn() {
        refit()
        panel.orderFrontRegardless()
        scheduleHide(after: ResultCards.autoHideAfter)
    }

    // Tears the panel down. Safe to call twice (ResultCards also calls it on removal).
    // With the panel's content dropped and the card removed from the stack, nothing retains
    // the Card (the view observes CardModel, which only weakly points back) — panel, hosting
    // view, view, model and thumbnail are all deallocated.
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

    // MARK: - actions (the UI buttons and the debug channel both go through here)

    func perform(_ action: CardAction) {
        switch action {
        case .restore: restoreOriginal()
        case .copy: performCopy()
        case .show: NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: event.path)])
        case .share: openShareMenu()
        case .close: owner.remove(self)
        }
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

    // MARK: - selection (click + ⌘C, J03b)

    // Exactly the code path of a click on the card body (the SwiftUI tap and `select <i>`):
    // the card becomes the only selected one and its panel takes key focus — without
    // activating Cloppy, so the frontmost app stays frontmost.
    func select() {
        guard !model.isError else { return }          // error cards: Close only, no selection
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

    // MARK: - hover + auto-hide

    // Auto-hide is paused by hover AND by an open Share menu / a running share (J03b) — all
    // through this one mechanism (the hover pause): paused cancels the hide clock, unpaused
    // restarts it at the full 8 s.
    private var hidePaused: Bool { hovered || menuPaused || sharePaused }

    // Called by the tracking area and by the debug "hover" command — identical path.
    func setHovered(_ value: Bool) {
        guard value != hovered else { return }
        hovered = value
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

    // Shares the card's file (its file URL) with one service. The card's panel anchors the
    // service's UI (sharingService(_:sourceWindowForShareItems:)); for the two third-party
    // extensions Cloppy activates itself — their sheets only come forward for an active
    // caller — while AirDrop's picker and Mail's window anchor to the source window alone.
    func share(with target: ShareTarget) {
        guard let service = availableShareServices().first(where: { $0.target == target })?.service
        else { return }
        service.delegate = self
        setSharePaused(true)                       // until didShareItems / didFailToShareItems
        if target.needsCallerActive { NSApp.activate() }
        Log.write("share \(target.canonicalName) \(event.path)")
        service.perform(withItems: [URL(fileURLWithPath: event.path)])
    }

    // `share-menu <i>` (J03b): what the Share menu would contain, without opening or sharing.
    func logShareMenu(index: Int) {
        let titles = availableShareServices().map { $0.service.title }
        Log.write("share-menu \(index) \(titles.isEmpty ? "(none)" : titles.joined(separator: ", "))")
    }

    // MARK: - drag + snapshot

    // The item provider the thumbnail's .onDrag hands to the drag session: dragging a thumbnail
    // into Finder, Mail, … provides the card's file as a file URL.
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

    // MARK: - sizing

    // A new status line can change the content height (error texts wrap); resize and re-stack.
    private func setStatus(_ text: String) {
        model.setStatus(text)
        refit()
        owner.layoutStack()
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

    private func refit() {
        hosting.layoutSubtreeIfNeeded()    // pick up the SwiftUI change before measuring
        let fitting = hosting.fittingSize
        panel.setContentSize(NSSize(width: ResultCards.cardWidth, height: ceil(fitting.height)))
    }
}

// The card's window (J03b): borderless + nonactivating as before, but it can become the key
// window (plain borderless NSWindow refuses) — that is what makes click + ⌘C work without
// activating Cloppy. Key equivalents are handled here because Cloppy has no main menu: ⌘C
// copies the selected card's file, every other key is quietly ignored (nothing in a card can
// consume a keypress, and a beep per stray key would be noise).
final class CardPanel: NSPanel {
    var onCopyKeyEquivalent: (() -> Bool)?

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            if event.modifierFlags.contains(.command),
               event.charactersIgnoringModifiers?.lowercased() == "c",
               onCopyKeyEquivalent?() == true { return }   // copied
            return                                       // any other key: ignored
        }
        super.sendEvent(event)
    }
}

// NSHostingView plus the hover tracking area that pauses the auto-hide.
final class CardHostingView<Content: View>: NSHostingView<Content> {
    var onHover: ((Bool) -> Void)?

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
}

// MARK: - the card's face

private struct CardView: View {
    @ObservedObject var model: CardModel

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            thumbnail
                .frame(width: 64, height: 64)
                .onDrag { model.dragItemProvider() ?? NSItemProvider() }
                .onTapGesture { }        // a click on the thumbnail neither selects nor drags (J03b)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.fileName)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(model.status)
                    .font(.system(size: 11))
                    .foregroundStyle(model.isError ? Color.red : Color.secondary)
                    .lineLimit(model.isError ? 3 : 2)
                    .fixedSize(horizontal: false, vertical: true)
                buttons
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: ResultCards.cardWidth, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.ultraThinMaterial))
        .overlay(selectionBorder)
        .contentShape(Rectangle())            // the whole card, padding included
        .onTapGesture { model.selectCard() }  // click = select (J03b; buttons and the thumbnail take their own clicks)
    }

    // The usual hairline, or a 2 pt accent border while the card is selected (J03b) —
    // controlAccentColor follows the system accent and adapts to light and dark mode.
    @ViewBuilder private var selectionBorder: some View {
        if model.selected {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(nsColor: .controlAccentColor), lineWidth: 2)
        } else {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 1)
        }
    }

    @ViewBuilder private var thumbnail: some View {
        if let image = model.thumbnail {
            Image(nsImage: image).resizable().scaledToFit()
        } else {
            Image(systemName: "photo")
                .font(.system(size: 24))
                .foregroundStyle(.secondary)
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if model.isError {
                actionButton(Card.title(for: .close), .close)   // error: Close only (§5.4)
            } else {
                ForEach(Card.buttonActions, id: \.self) { action in
                    actionButton(Card.title(for: action), action)
                        .disabled(action == .restore && model.restoreDisabled)
                }
            }
        }
        .font(.system(size: 10.5))
        .buttonStyle(.link)
    }

    private func actionButton(_ title: String, _ action: Card.CardAction) -> some View {
        Button(title) { model.perform(action) }
            .buttonStyle(.link)
            .lineLimit(1)
            .fixedSize()
    }
}

// MARK: - sharing delegate (J03b)

extension Card: NSSharingServiceDelegate {
    // The card's panel is the source window: the service's UI (AirDrop's device picker, Mail's
    // compose window, the extensions' sheets) anchors itself to it even though Cloppy is never
    // the active app.
    func sharingService(_ sharingService: NSSharingService,
                        sourceWindowForShareItems items: [Any],
                        sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>) -> NSWindow? {
        panel
    }

    func sharingService(_ sharingService: NSSharingService, willShareItems items: [Any]) {
        setSharePaused(true)
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        setSharePaused(false)
        Log.write("share \(shareTargetName(of: sharingService)) shared")
    }

    func sharingService(_ sharingService: NSSharingService,
                        didFailToShareItems items: [Any], error: Error) {
        setSharePaused(false)
        Log.write("share \(shareTargetName(of: sharingService)) failed: \(error.localizedDescription)")
    }

    private func shareTargetName(of service: NSSharingService) -> String {
        (objc_getAssociatedObject(service, &Card.shareTargetAssociationKey) as? ShareTarget)?.canonicalName
            ?? service.title
    }
}
