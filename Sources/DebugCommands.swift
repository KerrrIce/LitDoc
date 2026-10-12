// Debug-only control channel (job J03): with --debug-commands the app observes distributed
// notifications named com.lez.cloppy.debug whose object is a command string, and runs them on
// the main thread through the same code paths the UI uses. Without the flag nothing is
// registered at all. Commands (tests/J03.sh posts them via tests/postdebug.swift):
//   dump                          one "card …" line per card (top to bottom) + "cards <count>"
//   snapshot <folder>             render each card to <folder>/card-<index>.png
//   action <i> <restore|copy|show|close>   click that card's button (copy = the ⌘C path)
//   hover <i> <on|off>            pointer enters / leaves that card
//   drag <i>                      log the types and URL the thumbnail drag would provide
//   select <i>                    select that card (exactly a click on the card body; J03b)
//   keys <i> <spec>               key event through the panel's sendEvent, e.g. cmd-c (J03b)
//   share-menu <i>                log the Share menu's items, without opening it (J03b)
// There is deliberately no `action <i> share …`: tests must never actually share anything.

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
