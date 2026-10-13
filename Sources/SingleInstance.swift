// Single instance per cache folder (PLAN.md §4, job J07): an exclusive flock on
// <cache>/cloppy.lock, taken once at startup (main.swift) and held for the whole process
// lifetime — the fd is parked in a global and never closed, so the lock dies with the
// process. A second Cloppy on the same cache prints an error to stderr, logs one line and
// exits 75. --help/--print-config never reach this point (Config.parse exits first) and
// --optimise-copy is a one-shot that takes no lock either; tests use their own cache dirs,
// so they never collide with each other or a live install.

import Foundation

enum SingleInstance {
    private static var lockFD: Int32 = -1   // parked; closing it would release the lock

    static func take(cacheDir: String) {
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
            FileHandle.standardError.write(
                "Cloppy: another Cloppy is running on \(cacheDir); exiting\n".data(using: .utf8)!)
            Log.write("another Cloppy is running on \(cacheDir); exiting")
            exit(75)
        }
        lockFD = fd
    }
}
