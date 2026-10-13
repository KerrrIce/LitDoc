// The Share menu's fixed service list (PLAN.md §5.4, job J03b): exactly AirDrop, Mail, Blip
// and LocalSend, in this order. AirDrop and Mail are the named system services; Blip is a
// third-party share extension installed on this Mac (verified 2026-10-12 via
// `pluginkit -m -v -p com.apple.share-services`), found among the services the system offers
// for the card's file and identified by its extension identifier.
// J02b round 2 (2026-10-13): LocalSend is NO sharing service any more — its share extension
// never delivers the file on this Mac (Cloppy yields and even activates the app; nothing
// happens for the user), while `open -a LocalSend <file>` works instantly (the app declares
// it opens any file). The menu item hands the card's file to LocalSend.app directly via
// NSWorkspace open (see Card.openWithLocalSend in ResultCards.swift); if LocalSend.app is
// not installed, the item is left out.
// J03d: Blip is a hand-off service — its extension has no UI of its own (the
// NSExtensionPrincipalClass hands the file straight to the app), so Cloppy yields activation
// to net.blip.macos instead of pulling focus back; see Card.share(with:).
// J03d round 2: the share anchor is a tiny 2×2 pt point at the screen's centre — macOS dims
// a share's source window while its picker is up, and a full-size anchor showed up as a grey
// 480×361 pt rectangle behind the AirDrop picker. Blip windows are placed by the Blip app
// (user: let the app decide); the anchor never becomes the key window.

import AppKit

enum ShareTarget: CaseIterable {
    case airDrop
    case mail
    case blip        // net.blip.macos.share (/Applications/Utilities/Blip.app)
    case localSend   // opened AS AN APP (org.localsend.localsendApp), no share extension

    // LocalSend.app's bundle id — the app the menu item opens the file with (J02b round 2).
    static let localSendBundleID = "org.localsend.localsendApp"

    // LocalSend.app's URL, or nil when it is not installed (the menu item is left out then).
    var localSendAppURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: ShareTarget.localSendBundleID)
    }

    // The name in log lines ("share AirDrop <path>", "share: Blip not available").
    var canonicalName: String {
        switch self {
        case .airDrop: return "AirDrop"
        case .mail: return "Mail"
        case .blip: return "Blip"
        case .localSend: return "LocalSend"
        }
    }

    // Blip runs as an out-of-process share extension and only shows its sheet when the
    // caller is active; AirDrop's picker and Mail's compose window anchor themselves to the
    // source window on their own — so Cloppy activates itself only for Blip
    // ("activate Cloppy only if a service needs it to show its UI", J03b). LocalSend no
    // longer needs it: it is opened as an app, and NSWorkspace open activates it directly.
    var needsCallerActive: Bool {
        self == .blip
    }

    // The app Blip's extension forwards the file to (J03d): the Blip app — not Cloppy — owns
    // the focus once the share runs, so Cloppy yields activation to it (macOS cooperative
    // activation: it cannot come to the front while Cloppy, freshly activated so the
    // extension's sheet appears, holds the focus) and never returns focus afterwards. nil
    // for the system services and LocalSend (whose yield goes through its own open path).
    var handOffBundleID: String? {
        switch self {
        case .airDrop, .mail, .localSend: return nil
        case .blip: return "net.blip.macos"
        }
    }

    // The steps the card takes for this target, exactly as the `share-plan` debug command
    // logs them. LocalSend (J02b round 2) is a plain open-with-app — no extension, no
    // anchor; the others: Cloppy activates itself only for the Blip extension (its sheet
    // needs an active caller) and yields activation only to a hand-off service's app. The
    // anchor is never made key (J03d r2: the apps place their own windows).
    var sharePlan: String {
        if self == .localSend {
            return "open with \(ShareTarget.localSendBundleID)"
        }
        return [
            "activate \(needsCallerActive ? "yes" : "no")",
            "anchor key no",
            handOffBundleID.map { "yield to \($0)" } ?? "yield none",
        ].joined(separator: ", ")
    }

    // `share-plan <i> <service>` names the service by its canonical name.
    init?(canonicalName: String) {
        guard let match = ShareTarget.allCases.first(where: { $0.canonicalName == canonicalName })
        else { return nil }
        self = match
    }

    // Finds this target's NSSharingService: the named system service for AirDrop/Mail, or —
    // among the services the system offers for the file — the one whose extension identifier
    // matches, falling back to its localized title if that identifier is ever unavailable.
    // nil for LocalSend (J02b round 2: opened as an app, not shared through a service).
    func service(offered: [NSSharingService]) -> NSSharingService? {
        switch self {
        case .airDrop:
            return NSSharingService(named: .sendViaAirDrop)
        case .mail:
            return NSSharingService(named: .composeEmail)
        case .blip:
            return offered.first { sharingServiceIdentifier($0) == serviceIdentifier }
                ?? offered.first { $0.title == canonicalName }
        case .localSend:
            return nil
        }
    }

    // The service's ObjC "name" — the extension identifier for Blip, the system's service
    // names for AirDrop/Mail. Also the key init?(matching:) resolves a delegate's service
    // object by (J03e). nil for LocalSend, which no longer belongs to the sharing machinery.
    var serviceIdentifier: String? {
        switch self {
        case .airDrop: return "com.apple.share.AirDrop.send"
        case .mail: return "com.apple.share.Mail.compose"
        case .blip: return "net.blip.macos.share"
        case .localSend: return nil
        }
    }

    // The target a delegate's NSSharingService belongs to, matched by its identifier, then
    // by localized title (J03e). Only the FALLBACK in Card.finishShare, for a callback that
    // arrives without an active share remembered on the card — the normal path reads what
    // share(with:) remembered, because the delegate's service object is not always the
    // instance the share was resolved for. LocalSend never matches: it shares nothing any
    // more (J02b round 2).
    init?(matching service: NSSharingService) {
        let identifier = sharingServiceIdentifier(service)
        let sharingTargets = ShareTarget.allCases.filter { $0.serviceIdentifier != nil }
        let match = sharingTargets.first { $0.serviceIdentifier == identifier }
            ?? sharingTargets.first { $0.canonicalName == service.title }
        guard let match else { return nil }
        self = match
    }

    // "share: <name> not available" — once per app run, not on every menu (J03b).
    private static var loggedMissing = Set<String>()
    static func noteMissing(_ canonicalName: String) {
        if loggedMissing.insert(canonicalName).inserted {
            Log.write("share: \(canonicalName) not available")
        }
    }
}

// One Share-menu entry (J02b round 2): an NSSharingService for AirDrop/Mail/Blip — shared
// through the system machinery with the anchor and the delegate — or, for LocalSend, the
// app URL to open the card's file with (its share extension never delivers files on this
// Mac, PLAN.md §5.4). Title and icon come from the service, or from LocalSend.app itself.
struct ShareMenuItem {
    let target: ShareTarget
    let service: NSSharingService?   // nil for LocalSend
    let title: String                // the service's title, or "LocalSend"
    let image: NSImage?              // the service's icon, or LocalSend.app's own icon
    let appURL: URL?                 // LocalSend.app's URL; nil for the sharing services
}

// The invisible window share UIs anchor to (J03c; tiny since J03d round 2). Anchoring a
// share on the card's panel — which sits in the bottom-right corner of the screen — put the
// AirDrop picker ~100 pt past the right and bottom screen edges, its buttons unreachable.
// Instead every share anchors here: borderless, fully transparent, click-through,
// non-activating, hidden from screenshots like the cards, on all Spaces and at their level or
// higher, and centred on the stack screen's visible frame — so any picker or sheet that
// centres itself on the anchor sits fully on screen, on the same display as the cards.
// macOS dims a share's source window while its picker is up, so the anchor is as small as
// AppKit accepts (2×2 pt): the dimmed area shrinks to an invisible point while pickers still
// centre on it. Ordered in just before the service performs, ordered out again when the share
// ends (did share / did fail), or after a 10-minute safety timeout for a service that never
// calls back. One anchor is reused for every share; a use count keeps overlapping shares from
// hiding it under each other. It never becomes the key window (J03d round 2).
final class ShareAnchor {
    static let width: CGFloat = 2
    static let height: CGFloat = 2
    static let safetyTimeout: TimeInterval = 10 * 60

    private let panel: NSPanel
    private var liveShares = 0
    private var safetyWork: DispatchWorkItem?

    init(showInScreenshots: Bool) {
        panel = NSPanel(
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

    // The share finished (did share / did fail): hide the anchor once no share needs it.
    func end() {
        guard liveShares > 0 else { return }
        liveShares -= 1
        if liveShares == 0 { hide() }
    }

    static func frame(centredIn visible: NSRect) -> NSRect {
        // No .integral: rounding a 2 pt-tall rect out to whole points makes it 3 pt tall, and
        // nothing visible depends on this window's exact pixels (J03d round 2).
        NSRect(
            x: visible.midX - width / 2, y: visible.midY - height / 2,
            width: width, height: height
        )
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
private func sharingServiceIdentifier(_ service: NSSharingService) -> String? {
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
