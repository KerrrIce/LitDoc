// Single instance per cache folder (PLAN.md §4, job J07): an exclusive flock on
// <cache>/cloppy.lock, taken once at startup (main.swift) and held for the whole process
// lifetime — the fd is parked in a global and never closed, so the lock dies with the
// process. A second Cloppy on the same cache prints an error to stderr, logs one line and
// exits 75. --help/--print-config never reach this point (Config.parse exits first) and
// --optimise-copy is a one-shot that takes no lock either; tests use their own cache dirs,
// so they never collide with each other or a live install.
//
// J16 (PLAN §5.6, "Reaching Cloppy without the menu-bar icon"): a second copy started BY
// HAND (Spotlight, a double-click in Finder — maybe a different build of the bundle) is
// someone looking for Cloppy while its menu-bar icon is hidden. It asks the running
// instance to open its Settings window before exiting: a distributed notification whose
// object is the canonical cache dir, which only the instance on THAT cache answers. Hand
// launches only — the LaunchAgent (launchd sets XPC_SERVICE_NAME) and every launch with
// arguments of its own stay silent, so a KeepAlive restart loop can never pop up windows.

import Foundation

enum SingleInstance {
    static let openSettingsNotification = Notification.Name("com.lez.cloppy.open-settings")

    private static var lockFD: Int32 = -1   // parked; closing it would release the lock

    static func take(config: Config) {
        let cacheDir = config.cacheDir
        let path = (cacheDir as NSString).appendingPathComponent("cloppy.lock")
        // O_CLOEXEC: pngquant/oxipng must not inherit the lock fd (same as the log's fd).
        let fd = path.withCString { Darwin.open($0, O_WRONLY | O_CREAT | O_CLOEXEC, 0o644) }
        guard fd >= 0 else {
            let reason = String(cString: strerror(errno))
            FileHandle.standardError.write(
                "Cloppy: cannot open lock file \(path): \(reason)\n".data(using: .utf8)!)
            exit(73)
        }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            if launchedByHand(config: config) {
                // Ask the running instance on THIS cache to open its Settings window, then
                // exit below as always. deliverImmediately: this process is about to die.
                DistributedNotificationCenter().postNotificationName(
                    SingleInstance.openSettingsNotification,
                    object: Config.resolving(cacheDir),   // canonical (realpath) spelling,
                    userInfo: nil,                        // so /tmp and /private/tmp match
                    deliverImmediately: true)
                Log.write("asking the running Cloppy on \(cacheDir) to open settings")
            }
            FileHandle.standardError.write(
                "Cloppy: another Cloppy is running on \(cacheDir); exiting\n".data(using: .utf8)!)
            Log.write("another Cloppy is running on \(cacheDir); exiting")
            exit(75)
        }
        lockFD = fd
    }

    // "By hand" (§5.6): no arguments besides argv[0] and LaunchServices' own -psn_… ones,
    // AND not started by launchd (no XPC_SERVICE_NAME, or the literal "0" — the value
    // Apple's tooling uses for "not a service"). --debug-as-user-launch (tests) makes an
    // instance WITH test arguments behave the same, so J16 can run the check against a
    // scratch cache; the launchd test is never bypassed — a restart loop must stay silent.
    private static func launchedByHand(config: Config) -> Bool {
        if let xpc = ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"], xpc != "0" {
            return false
        }
        let args = CommandLine.arguments.dropFirst()
        if args.allSatisfy({ $0.hasPrefix("-psn_") }) { return true }
        return config.debugAsUserLaunch
    }
}
