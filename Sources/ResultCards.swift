// Floating result cards (PLAN.md §5.4): one borderless, non-activating NSPanel per result,
// with SwiftUI content in an NSHostingView. The stack sits in the bottom-right corner of the
// screen the mouse is on — newest at the bottom, at most 5, 8 pt gaps, 16 pt from the edges —
// and every card auto-hides 8 s after it appears, pausing while the pointer is over it.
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

    let pasteboardName: String?            // nil = the general pasteboard (Config --pasteboard)

    private let config: Config
    private var cards: [Card] = []         // index 0 = oldest = top card (also the dump order)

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
        case "action" where parts.count == 3, "hover" where parts.count == 3, "drag" where parts.count == 2:
            guard let index = Int(parts[1]), let card = card(at: index) else {
                Log.write("debug: no card \(parts.count > 1 ? parts[1] : "''") for: \(command)")
                return
            }
            handleCardCommand(card, index: index, verb: parts.count > 2 ? parts[2] : nil)
        default:
            Log.write("debug: unknown command: \(command)")
        }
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
    func dragItemProvider() -> NSItemProvider? { card?.dragItemProvider() }

    fileprivate func setStatus(_ text: String) { status = text }
    fileprivate func disableRestore() { restoreDisabled = true }
}

final class Card {
    enum CardAction { case restore, copy, show, close }

    let event: ResultEvent
    let panel: NSPanel
    let model: CardModel
    var status: String { model.status }
    private let hosting: CardHostingView<CardView>
    private unowned let owner: ResultCards

    private(set) var hovered = false
    private var hideAt: Date?                 // nil while hovered (paused)
    private var hideWork: DispatchWorkItem?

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
        let panel = NSPanel(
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
        hosting.onHover = { [weak self] on in self?.setHovered(on) }
        model.card = self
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
        panel.orderOut(nil)
        panel.contentView = nil
    }

    // MARK: - actions (the UI buttons and the debug channel both go through here)

    func perform(_ action: CardAction) {
        switch action {
        case .restore: restoreOriginal()
        case .copy: putFileOnPasteboard()
        case .show: NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: event.path)])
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

    // MARK: - hover + auto-hide

    // Called by the tracking area and by the debug "hover" command — identical path.
    func setHovered(_ value: Bool) {
        guard value != hovered else { return }
        hovered = value
        if value {
            cancelHide()                                   // never hides while hovered
        } else {
            scheduleHide(after: ResultCards.autoHideAfter) // hides 8 s after the pointer left
        }
    }

    var hidesInText: String {
        if hovered { return "paused" }
        guard let hideAt else { return "paused" }
        return String(format: "%.1f", max(0, hideAt.timeIntervalSinceNow))
    }

    private func scheduleHide(after interval: TimeInterval) {
        cancelHide()
        hideAt = Date().addingTimeInterval(interval)
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.hovered else { return }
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

    private func refit() {
        hosting.layoutSubtreeIfNeeded()    // pick up the SwiftUI change before measuring
        let fitting = hosting.fittingSize
        panel.setContentSize(NSSize(width: ResultCards.cardWidth, height: ceil(fitting.height)))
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
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(.quaternary, lineWidth: 1))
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
            if !model.isError {
                actionButton("Restore original", .restore)
                    .disabled(model.restoreDisabled)
                actionButton("Show in Finder", .show)
                actionButton("Copy", .copy)
            }
            actionButton("Close", .close)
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
