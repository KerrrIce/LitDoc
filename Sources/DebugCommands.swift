// Debug-only control channel (job J03): with --debug-commands the app observes distributed
// notifications named com.lez.cloppy.debug whose object is a command string, and runs them on
// the main thread through the same code paths the UI uses. Without the flag nothing is
// registered at all. Commands (tests/J03.sh posts them via tests/postdebug.swift):
//   dump                          one "card …" line per card (top to bottom) + "cards <count>"
//   snapshot <folder>             render each card to <folder>/card-<index>.png
//   action <i> <restore|copy|open|show>   click that card's hover button (copy = the ⌘C path;
//                                 open = the file with its default app)
//   action <i> open dry           log the default-app open line, without opening (J03c r2)
//   hover <i> <on|off>            pointer enters / leaves that card
//   drag <i>                      log the types and URL the file drag-out would provide
//   select <i>                    select that card (the selection half of a click)
//   click <i>                     single-click path: collapse the overlay + select (J03b r2)
//   doubleclick <i> dry           log the Preview open, without opening (J03b r2)
//   keys <i> <spec>               key event through the panel's sendEvent: cmd-c, cmd-x, c,
//                                 space (real Quick Look, centred on the stack screen);
//                                 "space dry" logs the line + the panel's frame only (J03b,
//                                 frame added J03c round 2)
//   swipe <i> <dx>                feed the drag-to-close handler dx points + release (J03b r2)
//   share-menu <i>                log the Share menu's items, without opening it (J03b)
//   share-anchor <i>              log the anchor window a share from card <i> would use —
//                                 created, centred and ordered in like a real share, then
//                                 ordered out again; nothing is shared (J03c)
//   share-plan <i> <service>       log the steps a real share with that service (AirDrop,
//                                 Mail, Blip, LocalSend) would take — activate, anchor key,
//                                 yield to <bundle id>, focus return — without sharing
//                                 anything (J03d)
//   clicks <i> <n> [dry]          deliver n mouse down/up pairs with clickCount 1…n through
//                                 the real mouseUp path, without moving the pointer; `dry`
//                                 makes the double-click's Preview open log-only (J03c).
//                                 Without `dry` Preview really opens (the real path — the
//                                 automated tests always pass `dry`).
// There is deliberately no `action <i> share …` and no non-dry `doubleclick`: tests must
// never actually share anything or open Preview/Quick Look.

import Foundation

final class DebugCommands {
    static let notificationName = Notification.Name("com.lez.cloppy.debug")

    private let cards: ResultCards
    private var observer: NSObjectProtocol?

    init(cards: ResultCards) {
        self.cards = cards
        observer = DistributedNotificationCenter.default().addObserver(
            forName: DebugCommands.notificationName, object: nil, queue: .main
        ) { [weak cards] note in
            guard let command = note.object as? String else { return }
            Log.write("debug \(command)")
            cards?.handle(command)
        }
        Log.write("debug commands enabled (\(DebugCommands.notificationName.rawValue))")
    }

    deinit {
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }
}
