// Debug-only control channel (job J03): with --debug-commands the app observes distributed
// notifications named com.lez.litdoc.debug whose object is a command string, and runs them on
// the main thread through the same code paths the UI uses. Without the flag nothing is
// registered at all. Commands (tests/J03.sh posts them via tests/postdebug.swift):
//   settings                      one "settings mode=…" line: the store's mode/file, every
//                                 monitored folder with its state (watching|missing|conflict),
//                                 the PNG/PDF outputs, the last refusal, paused=0|1 (J16),
//                                 window=0|1 (J11)
//   settings add-folder <path>    exactly what the window's + does after its open panel
//                                 returns <path> (remove-folder, png-out, pdf-out likewise;
//                                 open/close drive the window; pause on|off — J16 — is
//                                 exactly what the window's Pause switch calls)
//   dump                          one "card …" line per card (top to bottom) + "cards <count>";
//                                 each line also carries state=<running|done> and the running
//                                 card's progress=0.00–1.00 (J03d r2)
//   snapshot <folder>             render each card to <folder>/card-<index>.png
//   action <i> <restore|show|close>   click that card's hover button (close = the ⓧ
//                                 button's removal path, J03e)
//   hover <i> <on|off>            pointer enters / leaves that card
//   drag <i>                      log the types and URL the file drag-out would provide
//   drag <i> <dx> <steps>          a synthetic pointer drag (down, `steps` drags moving dx
//                                 points in total, up) through the panel's sendEvent —
//                                 the same mouseDown/Dragged/Up path a real drag takes; every
//                                 direction now records mode=fileDrag (no session: no real
//                                 pointer stream behind a synthetic event) and the card never
//                                 moves — closing is the ⓧ button's job (J03e)
//   click <i>                     the click code path: open the file with its default app —
//                                 nothing on running/error cards (J03e r2). With the launch
//                                 flag --debug-dry-open the open is log-only (tests)
//   click-real <i>                a real mouse down/up (clickCount 1) at the card's centre
//                                 through the panel's sendEvent — the hit-test path a real
//                                 click takes while the overlay is hidden; refuses to run
//                                 hovered (the centre is the Show-in-Finder button then)
//                                 (J03e r2)
//   close-click <i>               a real mouse down/up at the ⓧ's frame through the panel's
//                                 sendEvent — the hit-test path of a real click on the
//                                 corner button (J03e; hover the card first, hidden views
//                                 are not hit-testable)
//   share-menu <i>                log the Share menu's items, without opening it (J03b)
//   share-anchor <i>              log the anchor window a share from card <i> would use —
//                                 created, centred and ordered in like a real share, then
//                                 ordered out again; nothing is shared (J03c)
//   share-plan <i> <service>       log the steps a real share with that service (AirDrop,
//                                 Mail, Blip) would take — activate, anchor key, yield to
//                                 <bundle id> — or, for LocalSend, its open-with-app plan,
//                                 without sharing anything (J03d; LocalSend J02b round 2)
//   share-finish <i> <svc> [ok|cancel]   run share(with:)'s bookkeeping for that service
//                                 WITHOUT performing (no UI, no activation), then the card's
//                                 own delegate callback with a FRESH service instance —
//                                 proves finishShare resolves the ShareTarget it remembered
//                                 even when the delegate's object differs (J03e). LocalSend
//                                 refuses: it shares nothing any more (J02b round 2)
//   share-pick <i> <service>       exactly the Share-menu item's action for LocalSend — the
//                                 open-with-app path; LocalSend only (the other services
//                                 would show real share UI) and only with --debug-dry-open,
//                                 where it logs "share LocalSend: would open …" instead of
//                                 opening the app (J02b round 2)
//   menu                          log the menu-bar items (titles/states) and the icon name
//   menu pause|resume             the Pause item's action (MenuBar.swift, J07)
//   menu open-log                 the Open-log item's action (log-only with --debug-dry-open)
//   menu quit                     the Quit item's action: logs "stopped (quit)" and exit 0
//   reopen                        J16 (§5.6): applicationShouldHandleReopen exactly as
//                                 AppKit delivers it when the running LitDoc is opened
//                                 again (Spotlight/Finder/Dock) — the Settings window opens
//   fsevent <path> [flags]       feed <path> to exactly the code the FSEvents callback runs
//                                 (on the watcher's event queue), with the chosen flags —
//                                 created (default), removed, renamed, or a comma list (a
//                                 coalesced set); no real FSEvents needed (J12)
//   screen-change [drop]          post the display-parameter change notification the system
//                                 sends; `drop` first forgets the stack's screen like a real
//                                 disconnect would (J10: with no cards, nothing happens)
//   drag-moved / drag-up          exactly what the DragMonitor's .leftMouseDragged / .leftMouseUp
//                                 handlers do (J05; the app runs --debug-no-drag-monitor in
//                                 tests, so no monitor is installed to do it)
//   drop-sim <path>…              write the file URLs to the --drag-pasteboard pasteboard, then
//                                 call the zone view's REAL draggingEntered(_:) and
//                                 performDragOperation(_:) with a test NSDraggingInfo — the
//                                 same reading/filtering a real drop takes (paths must not
//                                 contain spaces; the command is space-split); PNGs and PDFs
//                                 are handled by type, in order (J05, J06)
//   promise-hover / promise-drop   J19: the same real draggingEntered / performDragOperation
//                                 over the --drag-pasteboard's CURRENT contents — nothing is
//                                 written; the test helper (tests/helpers/promisesrc.swift)
//                                 put promise / raw-data items there and records every data
//                                 request (the privacy proof)
//   promise-outcome <what>         J20: seed the NEXT promise-drop's reader boxes with an
//                                 outcome — error-url (an error plus a URL that must lose,
//                                 the 2026-10-21 live shape), error, or url-outside — so
//                                 the SAME receiveItem outcome logic runs headlessly (the
//                                 real receive needs a live drag session)
//   drop-hover <path>…            only draggingEntered — the zone highlights when the drag
//                                 holds a PNG (J05)
//   drop-exit                     only draggingExited — the highlight goes off (J05)
//   drop-update <n>               call the zone view's REAL draggingUpdated(_:) n times with
//                                 the last drop-hover/drop-sim test drag — the per-drag
//                                 acceptance cache must keep them all off the pasteboard
//                                 (J05 r2)
//   dump                          one "card …" line per card (top to bottom) + "cards <count>",
//                                 then the "zone …" line (visible/highlighted/frame/screen/
//                                 sharingType/reads) (J05); each card line also carries
//                                 state=<running|done> and the running card's
//                                 progress=0.00–1.00 (J03d r2)
//   snapshot <folder>             render each card to <folder>/card-<index>.png and the drop
//                                 zone to <folder>/zone.png
//   drag-item <i>                 log the pasteboard types card i's drag-out item writes — the
//                                 file URL AND com.lez.litdoc.optimised (J05)
// Removed in J03e round 2 with the interactions they drove: select, keys (⌘C/Space/Quick
// Look), doubleclick and clicks (Preview), `action open/copy`.
// There is deliberately no `action <i> share …`: tests must never actually share anything;
// card-click opens are made log-only by --debug-dry-open rather than a per-command flag.

import Foundation

final class DebugCommands {
    static let notificationName = Notification.Name("com.lez.litdoc.debug")

    private let cards: ResultCards
    private let menuBar: MenuBar
    private let dragMonitor: DragMonitor
    private let dropZone: DropZone
    private let settings: SettingsUI   // J11: the settings window + its adapters
    private weak var watchers: WatchManager?   // J12: `fsevent` routing + the dump failures line
    private let reopen: () -> Void     // J16: applicationShouldHandleReopen, exactly as
                                       // AppKit would deliver it (AppDelegate hands it over)
    private var observer: NSObjectProtocol?

    init(cards: ResultCards, menuBar: MenuBar, dragMonitor: DragMonitor, dropZone: DropZone,
         settings: SettingsUI, watchers: WatchManager, reopen: @escaping () -> Void) {
        self.cards = cards
        self.menuBar = menuBar
        self.dragMonitor = dragMonitor
        self.dropZone = dropZone
        self.settings = settings
        self.watchers = watchers
        self.reopen = reopen
        observer = DistributedNotificationCenter.default().addObserver(
            forName: DebugCommands.notificationName, object: nil, queue: .main
        ) { [weak cards, weak menuBar, weak dragMonitor, weak dropZone, weak settings, weak watchers] note in
            guard let command = note.object as? String else { return }
            Log.write("debug \(command)")
            // `menu …` drives the menu bar (J07), the drag/drop commands drive the drop zone
            // (J05), `dump`/`snapshot` cover the cards AND the zone, everything else the cards.
            if command == "menu" || command.hasPrefix("menu ") {
                menuBar?.handle(command)
            } else if command == "drag-moved" {
                dragMonitor?.handleDragEvent()
            } else if command == "drag-up" {
                dragMonitor?.handleMouseUp()
            } else if command == "drop-exit" {
                dropZone?.debugDropExit()
            } else if command == "promise-hover" {
                // J19: the zone's real draggingEntered over the named drag pasteboard's
                // CURRENT contents (the test helper wrote promise/raw-data items there).
                dropZone?.debugPromiseHover()
            } else if command == "promise-drop" {
                // J19: draggingEntered + performDragOperation over the current contents —
                // the full drop path for a drag that carries no file.
                dropZone?.debugPromiseDrop()
            } else if command.hasPrefix("promise-outcome ") {
                // J20: the reader outcome (error-url / error / url-outside) the NEXT
                // promise-drop's boxes are seeded with — the real receive cannot run
                // outside a drag session, but receiveItem's outcome logic runs unchanged.
                dropZone?.debugSetPromiseOutcome(String(command.dropFirst("promise-outcome ".count)))
            } else if command.hasPrefix("drop-sim ") || command.hasPrefix("drop-hover ") {
                let paths = command.split(separator: " ", omittingEmptySubsequences: true)
                    .dropFirst().map(String.init)
                if command.hasPrefix("drop-sim ") { dropZone?.debugDropSim(paths: paths) }
                else { dropZone?.debugDropHover(paths: paths) }
            } else if command.hasPrefix("drop-update ") {
                let count = command.split(separator: " ").dropFirst().first.flatMap { Int($0) } ?? 0
                dropZone?.debugDropUpdate(count: count)
            } else if command == "reopen" {
                // J16 (§5.6): what LaunchServices does when the user opens the running
                // LitDoc again — the Settings window must come up (R4).
                reopen()
            } else if command == "settings" || command.hasPrefix("settings ") {
                // J11: the settings store and its window (dump/open/close/add-folder/
                // remove-folder/png-out/pdf-out — thin adapters over the window's actions)
                settings?.handle(command)
            } else if command.hasPrefix("fsevent ") {
                // J12 (audit A07): simulate ONE FSEvents event through the exact code the
                // real callback runs — `fsevent <path> [created|removed|renamed,…]`
                // (default created; a comma list coalesces flags the way FSEvents does;
                // the path may contain spaces — the flags word, when given, is the last
                // token and never contains a slash).
                let rest = String(command.dropFirst("fsevent ".count))
                var path = rest
                var flags = FolderWatcher.debugFlags("created") ?? 0
                let tokens = rest.split(separator: " ")
                if tokens.count > 1, let last = tokens.last, !last.contains("/"),
                   let parsed = FolderWatcher.debugFlags(String(last)) {
                    flags = parsed
                    path = String(rest.dropLast(last.count)).trimmingCharacters(in: .whitespaces)
                }
                if !FolderWatcher.debugProcessEvent(path: path, flags: flags) {
                    Log.write("debug: fsevent: no watcher for \(path)")
                }
            } else if command == "dump" {
                cards?.handle(command)
                Log.write(dropZone?.dumpLine() ?? "zone absent")
                Log.write(watchers?.failuresLine() ?? "failures=[]")   // J12 (audit A12)
            } else if command.hasPrefix("snapshot "), let folder = command.split(separator: " ").last {
                cards?.handle(command)
                dropZone?.debugSnapshot(to: String(folder))
                settings?.debugSnapshot(to: String(folder))   // settings.png when the window is open
            } else {
                cards?.handle(command)
            }
        }
        Log.write("debug commands enabled (\(DebugCommands.notificationName.rawValue))")
    }

    deinit {
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }
}
