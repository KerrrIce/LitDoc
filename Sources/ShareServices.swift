// The Share menu's fixed service list (PLAN.md §5.4, job J03b): exactly AirDrop, Mail, Blip
// and LocalSend, in this order. AirDrop and Mail are the named system services; Blip and
// LocalSend are third-party share extensions installed on this Mac (verified 2026-10-12 via
// `pluginkit -m -v -p com.apple.share-services`), found among the services the system offers
// for the card's file and identified by their extension identifiers.

import AppKit

enum ShareTarget: CaseIterable {
    case airDrop
    case mail
    case blip        // net.blip.macos.share (/Applications/Utilities/Blip.app)
    case localSend   // org.localsend.localsendApp.ShareExtension (/Applications/LocalSend.app)

    // The name in log lines ("share AirDrop <path>", "share: Blip not available").
    var canonicalName: String {
        switch self {
        case .airDrop: return "AirDrop"
        case .mail: return "Mail"
        case .blip: return "Blip"
        case .localSend: return "LocalSend"
        }
    }

    // Blip and LocalSend run as out-of-process share extensions and only show their sheet when
    // the caller is active; AirDrop's picker and Mail's compose window anchor themselves to the
    // source window on their own — so Cloppy activates itself only for the two extensions
    // ("activate Cloppy only if a service needs it to show its UI", J03b).
    var needsCallerActive: Bool {
        self == .blip || self == .localSend
    }

    // Finds this target's service: the named system service for AirDrop/Mail, or — among the
    // services the system offers for the file — the one whose extension identifier matches,
    // falling back to its localized title if that identifier is ever unavailable.
    func service(offered: [NSSharingService]) -> NSSharingService? {
        switch self {
        case .airDrop:
            return NSSharingService(named: .sendViaAirDrop)
        case .mail:
            return NSSharingService(named: .composeEmail)
        case .blip:
            return offered.first { serviceIdentifier($0) == ShareTarget.blipIdentifier }
                ?? offered.first { $0.title == canonicalName }
        case .localSend:
            return offered.first { serviceIdentifier($0) == ShareTarget.localSendIdentifier }
                ?? offered.first { $0.title == canonicalName }
        }
    }

    private static let blipIdentifier = "net.blip.macos.share"
    private static let localSendIdentifier = "org.localsend.localsendApp.ShareExtension"

    // "share: <name> not available" — once per app run, not on every menu (J03b).
    private static var loggedMissing = Set<String>()
    static func noteMissing(_ canonicalName: String) {
        if loggedMissing.insert(canonicalName).inserted {
            Log.write("share: \(canonicalName) not available")
        }
    }
}

// NSSharingService's ObjC "name" property — "com.apple.share.AirDrop.send",
// "net.blip.macos.share", … — is not exposed to Swift on this SDK; KVC still reads it.
private func serviceIdentifier(_ service: NSSharingService) -> String? {
    guard service.responds(to: NSSelectorFromString("name")) else { return nil }
    return service.value(forKey: "name") as? String
}

// The services the system offers for one file URL — the input for building our menu.
// Deprecated in macOS 13 in favour of NSSharingServicePicker.standardShareMenuItem, which
// cannot produce this menu (it shows every service, and its submenu is only filled in
// lazily when it opens). The +sharingServicesForItems: class method still exists and does
// exactly what is needed; calling it through perform keeps the build warning-free.
func offeredSharingServices(for url: URL) -> [NSSharingService] {
    let selector = NSSelectorFromString("sharingServicesForItems:")
    guard NSSharingService.responds(to: selector),
          let services = NSSharingService.perform(selector, with: [url] as NSArray)?
              .takeUnretainedValue() as? [NSSharingService]
    else { return [] }
    return services
}
