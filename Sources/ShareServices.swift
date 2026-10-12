// The Share menu's fixed service list (PLAN.md §5.4, job J03b): exactly AirDrop, Mail, Blip
// and LocalSend, in this order. AirDrop and Mail are the named system services; Blip and
// LocalSend are third-party share extensions installed on this Mac (verified 2026-10-12 via
// `pluginkit -m -v -p com.apple.share-services`), found among the services the system offers
// for the card's file and identified by their extension identifiers.
// J03d: Blip and LocalSend are hand-off services — their extensions have no UI of their own
// (Blip's NSExtensionPrincipalClass hands the file straight to the app; LocalSend's ditto),
// so Cloppy yields activation to their app (net.blip.macos / org.localsend.localsendApp)
// instead of pulling focus back; see Card.share(with:) in ResultCards.swift.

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

    // The app a hand-off service's extension forwards the file to (J03d): Blip → the Blip
    // app, LocalSend → the LocalSend app. That app — not Cloppy — owns the focus once the
    // share runs, so Cloppy yields activation to it (macOS cooperative activation: it cannot
    // come to the front while Cloppy, freshly activated so the extension's sheet appears,
    // holds the focus) and never returns focus afterwards. nil for the system services,
    // whose pickers/composers are their own UI and anchor to the share anchor as before.
    var handOffBundleID: String? {
        switch self {
        case .airDrop, .mail: return nil
        case .blip: return "net.blip.macos"
        case .localSend: return "org.localsend.localsendApp"
        }
    }

    // AirDrop and Mail keep today's delegate behaviour (FocusReturn after the share, as for
    // Quick Look — J03b QC #3); the hand-off services do not: their app takes the focus over.
    var returnsFocus: Bool { handOffBundleID == nil }

    // The steps share(with:) performs for this target, exactly as the `share-plan` debug
    // command logs them (J03d): Cloppy activates itself and makes the share anchor key only
    // for the two extensions (their sheets need an active caller and follow the key window,
    // J03c), yields activation only to a hand-off service's app, and returns focus only for
    // the system services.
    var sharePlan: String {
        [
            "activate \(needsCallerActive ? "yes" : "no")",
            "anchor key \(needsCallerActive ? "yes" : "no")",
            handOffBundleID.map { "yield to \($0)" } ?? "yield none",
            "focus return \(returnsFocus ? "yes" : "no")",
        ].joined(separator: ", ")
    }

    // `share-plan <i> <service>` names the service by its canonical name.
    init?(canonicalName: String) {
        guard let match = ShareTarget.allCases.first(where: { $0.canonicalName == canonicalName })
        else { return nil }
        self = match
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

// The anchor's own panel class (J03c round 2): able to become the key window. The two share
// extensions (Blip, LocalSend) place their sheet wherever the app's key window is — with the
// plain borderless panel (canBecomeKey = false) that was nothing, and their sheets appeared
// on the main/built-in display instead of the stack's. Making the centred anchor key right
// after Cloppy activates pins their sheet to the anchor's screen. The panel stays fully
// transparent and click-through, so being key changes nothing the user can see or hit.
final class ShareAnchorPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

// The invisible window share UIs anchor to (J03c). Anchoring a share on the card's panel —
// which sits in the bottom-right corner of the screen — put the AirDrop picker ~100 pt past
// the right and bottom screen edges, its buttons unreachable; the extensions' sheets went
// to whatever display held the key window. Instead every share anchors here: borderless,
// fully transparent, click-through, non-activating, hidden from screenshots like the cards,
// on all Spaces and at their level or higher, 480×360 (a share sheet's ballpark) and centred
// on the stack screen's visible frame — so any picker or sheet that centres itself on the
// anchor sits fully on screen, on the same display as the cards. Ordered in just before the
// service performs, ordered out again when the share ends (did share / did fail), or after a
// 10-minute safety timeout for a service that never calls back. One anchor is reused for
// every share; a use count keeps overlapping shares from hiding it under each other.
final class ShareAnchor {
    static let width: CGFloat = 480
    static let height: CGFloat = 360
    static let safetyTimeout: TimeInterval = 10 * 60

    private let panel: ShareAnchorPanel
    private var liveShares = 0
    private var safetyWork: DispatchWorkItem?

    init(showInScreenshots: Bool) {
        panel = ShareAnchorPanel(
            contentRect: NSRect(x: 0, y: 0, width: ShareAnchor.width, height: ShareAnchor.height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating                 // the cards' level — never below them
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear          // fully transparent, and shadowless …
        panel.hasShadow = false                 // … so nothing of it is ever visible
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.sharingType = showInScreenshots ? .readOnly : .none   // hidden like the cards
    }

    var window: NSWindow { panel }

    // The delegate's source-frame callback gets the same centred rect: the share UI's
    // transition starts mid-screen instead of at the card in the corner.
    var sourceFrame: NSRect { panel.frame }

    // Centres the anchor on the screen's visible frame and orders it in — called just
    // before performing a share service. Returns the window the service should anchor to.
    @discardableResult
    func begin(visibleFrame: NSRect?) -> NSWindow {
        if let visibleFrame {
            panel.setFrame(ShareAnchor.frame(centredIn: visibleFrame), display: false)
        }
        panel.orderFrontRegardless()
        liveShares += 1
        armSafetyTimeout()
        return panel
    }

    // The share extensions follow the key window when placing their sheet (J03c round 2),
    // so Blip/LocalSend shares make the anchor key — after Cloppy activates, before the
    // service performs — and their sheet lands on the anchor's (the stack's) screen.
    func makeKey() {
        panel.makeKey()
    }

    // The share finished (did share / did fail): hide the anchor once no share needs it.
    func end() {
        guard liveShares > 0 else { return }
        liveShares -= 1
        if liveShares == 0 { hide() }
    }

    static func frame(centredIn visible: NSRect) -> NSRect {
        NSRect(
            x: visible.midX - width / 2, y: visible.midY - height / 2,
            width: width, height: height
        ).integral
    }

    private func hide() {
        safetyWork?.cancel()
        safetyWork = nil
        panel.orderOut(nil)
    }

    // If neither delegate callback ever arrives (a picker the user closed some other way),
    // the anchor goes away on its own instead of lingering on screen forever.
    private func armSafetyTimeout() {
        safetyWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Log.write("share anchor safety timeout")
            self.liveShares = 0
            self.hide()
        }
        safetyWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + ShareAnchor.safetyTimeout, execute: work)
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
