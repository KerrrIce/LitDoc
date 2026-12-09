// Launch arguments and the paths they control (PLAN.md §6).
// Everything is optional; the defaults point at the user's real folders, so tests redirect
// each path with a launch argument into a scratch folder instead (like dmg-watch's folder arg).

import Foundation

struct Config {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.2.0"

    let watch: String?           // nil = no folder watching (FolderWatcher arrives with job J02)
    let optimizedDir: String     // never created at startup, only when first needed (job J05)
    let cacheDir: String         // clipboard/ work/ are created at startup (backups/ went with the
                                // in-place writes, J02b: the original itself is the backup now)
    let logFile: String
    let showInScreenshots: Bool  // debug flag: let cards appear in screenshots (job J03)
    let toolsDir: String?         // explicit override; nil uses bundle and Homebrew paths (PLAN.md §4)
    let pasteboardName: String?   // nil = the general pasteboard (job J02: --pasteboard)
    let rescanInterval: Double    // seconds between safety rescans (PLAN.md §4, job J02)
    let debugNoFSEvents: Bool     // tests: no FSEvents stream, rescans only (simulates a missed event)
    let debugCommands: Bool       // tests/QC: accept com.lez.litdoc.debug commands (job J03)
    let debugSlowTools: Double    // tests: sleep this long before each tool run (running-card checks)
    let debugDryOpen: Bool        // tests: a card click logs the open without opening anything (J03e r2)
    let dragPasteboardName: String?  // nil = the real NSPasteboard(name: .drag) (J05: --drag-pasteboard, tests)
    let debugNoDragMonitor: Bool     // tests: no global drag monitors installed (--debug-no-drag-monitor)
    let debugMouseButtonsUp: Bool    // tests: pressedMouseButtons counts as 0 (--debug-mouse-buttons-up)
    let debugSlowDragRead: Double    // tests: the background drag read sleeps first (--debug-slow-drag-read)
    let debugSlowDestRead: Double    // J13 tests (audit B08): a read the DESTINATION makes
                                     // itself sleeps first — a dump must stay fast anyway
    let debugPromiseTimeout: Double  // J19 tests: a promised file that has not arrived
                                     // after this many seconds (default 60) falls back to
                                     // the dragged data or fails (--debug-promise-timeout)
    let optimiseCopy: String?     // one-shot: optimise a copy of this file into --optimized-dir, then exit
    let toolTimeout: Double       // per-tool deadline in seconds (audit A04); SIGTERM, then SIGKILL
    let debugFail: DebugFail?     // tests only (audit A06): fail one publishing step on purpose
    let pdfDir: String?           // J11: command-line PDF output (default: --optimized-dir's)
    let gsTimeout: Double         // J06: Ghostscript AND render-check deadline (default 600 s)
    let debugPdfRecipe: String?   // J06 tests: --debug-pdf-recipe ebook15 = the known-bad variant
    let compressPdf: String?      // J06 one-shot: compress a copy of this PDF into the PDF
                                  // output folder, print path/dpi/check, exit
    let settingsFile: String      // J11: the settings store (file mode only)
    let debugDefaultRoot: String? // J11 tests: build the store defaults under this root, not ~
    let noClipboard: Bool         // J06 r2: command-line mode's clipboard switch off (§5.6);
                                  // file mode ignores this and reads the store
    let debugNoActivate: Bool     // J11 tests: show windows without activating LitDoc
    let settingsFromCommandLine: Bool  // J11: --watch/--optimized-dir given → the store is
                                       // neither read nor written; folders come from the flags
    let debugFailureCap: Int?          // J12 tests (audit A12): cap the failure memory at
                                       // <n> records instead of 1000 (oldest drop first)
    let renderCheck: (original: String, candidate: String)?   // J13 (audit B04): hidden
                                       // child mode — run the render check and print one
                                       // machine-readable line; PDFCompressor spawns this
                                       // so the whole check is killable under --gs-timeout
    let debugAsUserLaunch: Bool         // J16 tests (hidden --debug-as-user-launch): an
                                       // instance WITH test arguments behaves exactly like a
                                       // hand-started copy for the single-instance check
                                       // (posts com.lez.litdoc.open-settings and exits 75);
                                       // the launchd check is never bypassed

    private static let usage = [
        "usage: LitDoc [--watch <folder>] [--optimized-dir <folder>] [--cache-dir <folder>]",
        "              [--log <file>] [--tools-dir <folder>] [--pasteboard <name>]",
        "              [--rescan-interval <seconds>] [--tool-timeout <seconds>]",
        "              [--optimise-copy <file>] [--debug-commands] [--show-in-screenshots]",
        "              [--debug-no-fsevents] [--print-config] [--help]",
        "",
        "  --watch <folder>            folder to watch for new PNGs (command-line mode; the",
        "                              installed app reads its folders from settings.json —",
        "                              the Settings window, ⌘,)",
        "  --optimized-dir <folder>    where the optimised copies are written (command-line",
        "                              mode; the installed app uses the Settings window);",
        "                              must NOT be the --watch folder",
        "                              (default: ~/Documents/LitDocBk)",
        "  --pdf-dir <folder>          PDF output folder for dropped PDFs (command-line mode",
        "                              only; defaults to --optimized-dir; the installed app",
        "                              stores it in its Settings window, §5.6)",
        "  --settings-file <path>      the settings store (default:",
        "                              ~/Library/Application Support/LitDoc/settings.json);",
        "                              ignored — never read, never written — with",
        "                              --watch/--optimized-dir (tests always pass one under /tmp)",
        "  --cache-dir <folder>        cache root with clipboard/ and work/ inside",
        "                              (default: ~/Library/Caches/LitDoc)",
        "  --log <file>                log file (default: ~/Library/Logs/litdoc.log)",
        "  --tools-dir <folder>        use only this directory for pngquant, oxipng, and gs",
        "                              (default: bundled tools, then standard Homebrew paths)",
        "  --pasteboard <name>         write results to NSPasteboard(name:) instead of the general",
        "                              pasteboard (tests use this to leave the real clipboard alone)",
        "  --drag-pasteboard <name>    the DragMonitor reads this named pasteboard instead of the real",
        "                              drag pasteboard NSPasteboard(name: .drag) (tests never write",
        "                              the real one)",
        "  --rescan-interval <seconds> safety rescan every N seconds, default 60",
        "  --tool-timeout <seconds>    per-tool deadline: a pngquant/oxipng run longer than this",
        "                              is killed and fails that file; the queue carries on",
        "                              (default 120)",
        "  --optimise-copy <file>      one-shot: optimise a copy of <file> into --optimized-dir,",
        "                              print its path and exit (no watching, no pasteboard)",
        "  --compress-pdf <file>       one-shot (J06): compress a copy of <file> with Clop's",
        "                              Ghostscript recipe into the PDF output folder, print the",
        "                              copy's path, DPI and render-check result, exit",
        "  --gs-timeout <seconds>      Ghostscript and render-check deadline: a run longer than",
        "                              this is killed and fails that PDF; the queue carries on",
        "                              (default 600)",
        "  --debug-pdf-recipe <name>   tests only: use a different Ghostscript recipe —",
        "                              'ebook15' is the known-bad /ebook+1.5+LeaveColorUnchanged",
        "                              variant that drops figures, exercising the warning path",
        "  --show-in-screenshots       let result cards appear in screenshots (debug)",
        "  --debug-no-fsevents         don't start the FSEvents stream; rely on rescans (tests)",
        "  --debug-commands            accept com.lez.litdoc.debug distributed notifications that", 
        "                              drive the result cards and the menu bar (tests/QC;",
        "                              dump/snapshot/action/hover/drag/click/click-real/",
        "                              close-click/share-menu/share-finish/screen-change/menu)",
        "  --debug-dry-open             a card click logs the default-app open without opening",
        "                              anything (tests)",
        "  --debug-slow-tools <secs>   sleep <secs> before each pngquant/oxipng run, so the",
        "                              running card's progress ring can be observed (tests)",
        "  --debug-no-drag-monitor     install no global drag monitors; --debug-commands drives the",
        "                              very same handlers instead (tests)",
        "  --debug-mouse-buttons-up    NSEvent.pressedMouseButtons counts as 0 — exercises the drop",
        "                              zone's 2 s safety net without reading the real mouse (tests)",
        "  --debug-slow-drag-read <s>  the background drag-pasteboard read sleeps <s> seconds first,",
        "                              proving the main thread stays responsive while it is pending",
        "                              (tests)",
        "  --debug-slow-dest-read <s>  tests (audit B08): a pasteboard read the DROP ZONE's",
        "                              destination callbacks make themselves sleeps <s> first —",
        "                              with --debug-slow-drag-read this proves hovering/dropping",
        "                              reuse the background snapshot instead of reading on main",
        "  --debug-promise-timeout <s>  tests (J19): a promised file that has not arrived in",
        "                              the receive folder after <s> seconds (default 60) falls",
        "                              back to the dragged data, or fails with an error card", 
        "  --debug-fail <step>         tests only: make one publishing step fail — tag-copy,",
        "                              publish or tag-original (nothing may be left behind);",
        "                              replace-before-tag / symlink-before-tag swap the source",
        "                              right before tagging (audit B03 race simulations)",
        "  --debug-failure-cap <n>     tests only: cap the failure memory at <n> records",
        "                              instead of 1000 (the oldest records drop first)",
        "  --render-check <orig> <cand>  hidden (audit B04): run the PDF render check on the",
        "                              two files, print one machine-readable line, exit —",
        "                              the PDF pipeline spawns this in a killable child",
        "  --debug-default-root <dir>  tests: build the default settings (monitored folder,",
        "                              output folders) under <dir> instead of the home folder",
        "  --debug-no-activate         tests: bring LitDoc's windows to the front WITHOUT",
        "                              activating the app or touching the user's front app",
        "  --no-clipboard              command-line mode: the 'Copy results to the clipboard'",
        "                              switch starts OFF (file mode reads it from settings.json)",
        "  --print-config              print the resolved settings and exit",
        "  --help                      show this help and exit",
    ].joined(separator: "\n")

    // Parses argv (argv[0] skipped). Exits by itself for --help, --print-config and bad
    // input, before anything is created or logged.
    static func parse(_ args: [String]) -> Config {
        var watch: String?
        var optimizedDir: String?
        var cacheDir: String?
        var logFile: String?
        var toolsDir: String?
        var pasteboardName: String?
        var rescanInterval: Double?
        var optimiseCopy: String?
        var showInScreenshots = false
        var debugNoFSEvents = false
        var debugCommands = false
        var debugDryOpen = false
        var debugSlowTools: Double?
        var printConfig = false
        var toolTimeout: Double?
        var debugFail: DebugFail?
        var dragPasteboardName: String?
        var debugNoDragMonitor = false
        var debugMouseButtonsUp = false
        var debugSlowDragRead: Double?
        var debugSlowDestRead: Double?
        var debugPromiseTimeout: Double?
        var pdfDir: String?
        var settingsFile: String?
        var debugDefaultRoot: String?
        var debugNoActivate = false
        var noClipboard = false
        var gsTimeout: Double?
        var debugPdfRecipe: String?
        var compressPdf: String?
        var debugFailureCap: Int?
        var renderCheck: (original: String, candidate: String)?
        var debugAsUserLaunch = false

        var i = 1
        var gaveOptimizedDir = false
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--watch", "--optimized-dir", "--cache-dir", "--log", "--tools-dir",
                 "--pasteboard", "--rescan-interval", "--optimise-copy", "--debug-slow-tools",
                 "--tool-timeout", "--debug-fail", "--drag-pasteboard", "--debug-slow-drag-read",
                 "--debug-slow-dest-read", "--debug-promise-timeout",
                 "--pdf-dir", "--settings-file", "--debug-default-root", "--gs-timeout",
                 "--debug-pdf-recipe", "--compress-pdf", "--debug-failure-cap":
                guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                    usageError("missing value for \(arg)")
                }
                let value = args[i + 1]
                switch arg {
                case "--watch": watch = resolveWatchFolder(value)
                case "--optimized-dir": optimizedDir = expand(value); gaveOptimizedDir = true
                case "--cache-dir": cacheDir = expand(value)
                case "--log": logFile = expand(value)
                case "--tools-dir": toolsDir = expand(value)
                case "--pasteboard": pasteboardName = value
                case "--drag-pasteboard": dragPasteboardName = value
                case "--pdf-dir": pdfDir = expand(value)
                case "--settings-file": settingsFile = expand(value)
                case "--debug-default-root": debugDefaultRoot = expand(value)
                case "--debug-pdf-recipe":
                    guard value == "ebook15" else {
                        usageError("--debug-pdf-recipe needs ebook15, got: \(value)")
                    }
                    debugPdfRecipe = value
                case "--gs-timeout":
                    guard let seconds = Double(value), seconds > 0 else {
                        usageError("--gs-timeout needs a positive number of seconds, got: \(value)")
                    }
                    gsTimeout = seconds
                case "--compress-pdf": compressPdf = expand(value)
                case "--rescan-interval":
                    guard let seconds = Double(value), seconds > 0 else {
                        usageError("--rescan-interval needs a positive number of seconds, got: \(value)")
                    }
                    rescanInterval = seconds
                case "--tool-timeout":
                    guard let seconds = Double(value), seconds > 0 else {
                        usageError("--tool-timeout needs a positive number of seconds, got: \(value)")
                    }
                    toolTimeout = seconds
                case "--debug-slow-tools":
                    guard let seconds = Double(value), seconds >= 0 else {
                        usageError("--debug-slow-tools needs a non-negative number of seconds, got: \(value)")
                    }
                    debugSlowTools = seconds
                case "--debug-slow-drag-read":
                    guard let seconds = Double(value), seconds >= 0 else {
                        usageError("--debug-slow-drag-read needs a non-negative number of seconds, got: \(value)")
                    }
                    debugSlowDragRead = seconds
                case "--debug-slow-dest-read":
                    guard let seconds = Double(value), seconds >= 0 else {
                        usageError("--debug-slow-dest-read needs a non-negative number of seconds, got: \(value)")
                    }
                    debugSlowDestRead = seconds
                case "--debug-promise-timeout":
                    guard let seconds = Double(value), seconds >= 0.1 else {
                        usageError("--debug-promise-timeout needs a number of seconds (>= 0.1), got: \(value)")
                    }
                    debugPromiseTimeout = seconds
                case "--debug-fail":
                    guard let step = DebugFail(rawValue: value) else {
                        usageError("--debug-fail needs tag-copy, publish, tag-original, "
                            + "replace-before-tag or symlink-before-tag, got: \(value)")
                    }
                    debugFail = step
                case "--debug-failure-cap":
                    guard let cap = Int(value), cap >= 1 else {
                        usageError("--debug-failure-cap needs a positive number, got: \(value)")
                    }
                    debugFailureCap = cap
                default: optimiseCopy = expand(value)
                }
                i += 2
            case "--render-check":
                // Two values (audit B04) — the hidden child mode the PDF pipeline spawns.
                guard i + 2 < args.count, !args[i + 1].hasPrefix("-"), !args[i + 2].hasPrefix("-")
                else {
                    usageError("--render-check needs two file paths: <original> <candidate>")
                }
                renderCheck = (expand(args[i + 1]), expand(args[i + 2]))
                i += 3
            case "--show-in-screenshots":
                showInScreenshots = true
                i += 1
            case "--debug-no-fsevents":
                debugNoFSEvents = true
                i += 1
            case "--debug-commands":
                debugCommands = true
                i += 1
            case "--debug-dry-open":
                debugDryOpen = true
                i += 1
            case "--debug-no-drag-monitor":
                debugNoDragMonitor = true
                i += 1
            case "--debug-mouse-buttons-up":
                debugMouseButtonsUp = true
                i += 1
            case "--debug-no-activate":
                debugNoActivate = true
                i += 1
            case "--no-clipboard":
                noClipboard = true
                i += 1
            case "--debug-as-user-launch":
                // J16 tests only (hidden, like --render-check): see the property comment.
                debugAsUserLaunch = true
                i += 1
            case "--print-config":
                printConfig = true
                i += 1
            case "--help":
                print(usage)
                exit(0)
            default:
                if arg.hasPrefix("-psn_") { i += 1; continue }  // old LaunchServices launch argument
                usageError("unknown argument: \(arg)")
            }
        }

        let config = Config(
            watch: watch,
            optimizedDir: optimizedDir ?? expand("~/Documents/LitDocBk"),   // PLAN §1/§6:
                                                                           // the user renamed
                                                                           // OptimizedPics
            cacheDir: cacheDir ?? expand("~/Library/Caches/LitDoc"),
            logFile: logFile ?? expand("~/Library/Logs/litdoc.log"),
            showInScreenshots: showInScreenshots,
            toolsDir: toolsDir,
            pasteboardName: pasteboardName,
            rescanInterval: rescanInterval ?? 60,
            debugNoFSEvents: debugNoFSEvents,
            debugCommands: debugCommands,
            debugSlowTools: debugSlowTools ?? 0,
            debugDryOpen: debugDryOpen,
            dragPasteboardName: dragPasteboardName,
            debugNoDragMonitor: debugNoDragMonitor,
            debugMouseButtonsUp: debugMouseButtonsUp,
            debugSlowDragRead: debugSlowDragRead ?? 0,
            debugSlowDestRead: debugSlowDestRead ?? 0,
            debugPromiseTimeout: debugPromiseTimeout ?? 60,
            optimiseCopy: optimiseCopy,
            toolTimeout: toolTimeout ?? 120,
            debugFail: debugFail,
            pdfDir: pdfDir,
            gsTimeout: gsTimeout ?? 600,
            debugPdfRecipe: debugPdfRecipe,
            compressPdf: compressPdf,
            settingsFile: settingsFile ?? expand("~/Library/Application Support/LitDoc/settings.json"),
            debugDefaultRoot: debugDefaultRoot,
            noClipboard: noClipboard,
            debugNoActivate: debugNoActivate,
            settingsFromCommandLine: watch != nil || gaveOptimizedDir,
            debugFailureCap: debugFailureCap,
            renderCheck: renderCheck,
            debugAsUserLaunch: debugAsUserLaunch
        )
        // J02b: the optimized dir must never be the watched folder — LitDoc would watch (and
        // re-process) its own tagged copies, and a screenshot would collide with itself.
        // Both sides resolved like FSEvents sees them (realpath, /tmp → /private/tmp).
        if let watch, watch == resolving(config.optimizedDir) {
            usageError("--watch and --optimized-dir must not be the same folder: \(watch)")
        }
        if let watch, let pdfDir = config.pdfDir, watch == resolving(pdfDir) {
            // J11: an output folder can never be a monitored folder (PLAN §5.6) — the same
            // rule the Settings store enforces, checked here for the command-line overrides.
            usageError("--watch and --pdf-dir must not be the same folder: \(watch)")
        }
        if printConfig {  // resolved settings only: nothing is created, nothing is logged
            print("watch: \(watch ?? "none")")
            print("optimizedDir: \(config.optimizedDir)")
            print("cacheDir: \(config.cacheDir)")
            print("logFile: \(config.logFile)")
            print("showInScreenshots: \(showInScreenshots)")
            print("toolsDir: \(config.toolsDir ?? "automatic")")
            for name in ["pngquant", "oxipng", "gs"] {
                print("tool.\(name): \(config.toolURL(name).path)")
            }
            print("pasteboard: \(pasteboardName ?? "general")")
            print("rescanInterval: \(config.rescanInterval)")
            print("debugNoFSEvents: \(debugNoFSEvents)")
            print("debugCommands: \(debugCommands)")
            print("debugSlowTools: \(debugSlowTools ?? 0)")
            print("debugDryOpen: \(debugDryOpen)")
            print("dragPasteboard: \(dragPasteboardName ?? "drag")")
            print("debugNoDragMonitor: \(debugNoDragMonitor)")
            print("debugMouseButtonsUp: \(debugMouseButtonsUp)")
            print("debugSlowDragRead: \(debugSlowDragRead ?? 0)")
            print("debugPromiseTimeout: \(config.debugPromiseTimeout)")
            print("optimiseCopy: \(optimiseCopy ?? "none")")
            print("toolTimeout: \(config.toolTimeout)")
            print("debugFail: \(debugFail?.rawValue ?? "none")")
            print("pdfDir: \(pdfDir ?? "same as optimizedDir")")
            print("gsTimeout: \(config.gsTimeout)")
            print("debugPdfRecipe: \(debugPdfRecipe ?? "none")")
            print("compressPdf: \(compressPdf ?? "none")")
            print("debugNoActivate: \(debugNoActivate)")
            print("clipboard: \(noClipboard ? "off (--no-clipboard)" : "on")")
            print("debugFailureCap: \(debugFailureCap.map(String.init) ?? "1000")")
            // J11: the settings the app would run with (read-only — nothing is created)
            let preview = Settings.peek(config: config)
            print("settingsMode: \(preview.mode)")
            print("settingsFile: \(preview.file)")
            print("monitoredFolders: \(preview.monitored.isEmpty ? "none" : preview.monitored.joined(separator: " | "))")
            print("pngOutputFolder: \(preview.png)")
            print("pdfOutputFolder: \(preview.pdf)")
            exit(0)
        }
        return config
    }

    // Startup side effects (skipped entirely by --print-config): the cache subfolders and the
    // log's parent folder. The optimized dir is deliberately NOT created here.
    func prepareFilesystem() {
        let fm = FileManager.default
        for sub in ["clipboard", "work"] {
            let dir = (cacheDir as NSString).appendingPathComponent(sub)
            do { try fm.createDirectory(atPath: dir, withIntermediateDirectories: true) }
            catch { creationError(dir) }
        }
        let logDir = (logFile as NSString).deletingLastPathComponent
        do { try fm.createDirectory(atPath: logDir, withIntermediateDirectories: true) }
        catch { creationError(logDir) }
    }

    func toolURL(_ name: String) -> URL {
        if let toolsDir {
            return URL(fileURLWithPath: toolsDir, isDirectory: true).appendingPathComponent(name)
        }

        #if arch(x86_64)
        let architecture = "x86_64"
        let prefixes = ["/usr/local/bin", "/opt/homebrew/bin"]
        #else
        let architecture = "arm64"
        let prefixes = ["/opt/homebrew/bin", "/usr/local/bin"]
        #endif
        let homebrew = prefixes.map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(name) }
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("Tools/\(architecture)/bin/\(name)")
        let candidates = [bundled].compactMap { $0 } + homebrew
        let files = FileManager.default
        return candidates.first { candidate in
            var isDirectory: ObjCBool = false
            return files.fileExists(atPath: candidate.path, isDirectory: &isDirectory)
                && !isDirectory.boolValue && files.isExecutableFile(atPath: candidate.path)
        } ?? homebrew[0]
    }

    // "~" and relative paths become absolute. No symlink resolution (that's resolveWatchFolder's
    // job, via realpath).
    private static func expand(_ path: String) -> String {
        let tilde = (path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: tilde).standardizedFileURL.path
    }

    // realpath, not URL.resolvingSymlinksInPath: the latter maps /private/tmp back to /tmp,
    // unlike FSEvents (dmg-watch.swift). The folder must exist.
    private static func resolveWatchFolder(_ raw: String) -> String {
        let path = expand(raw)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              isDirectory.boolValue,
              let resolved = realpath(path, nil) else {
            FileHandle.standardError.write("LitDoc: --watch folder does not exist: \(raw)\n".data(using: .utf8)!)
            exit(66)
        }
        return String(cString: resolved)
    }

    // realpath, tolerating a tail that does not exist yet (the optimized dir and the
    // settings folders are created only when needed): resolve the deepest existing
    // ancestor, then re-attach the rest — so "/tmp/x/opt" and "/private/tmp/x/opt"
    // compare equal in the same-folder guard. J11: also Settings' canonical form.
    static func resolving(_ path: String) -> String {
        var partial = path
        var tail: [String] = []
        while true {
            if let resolved = realpath(partial, nil) {
                let base = String(cString: resolved)
                free(resolved)
                return tail.reversed().reduce(base) { $0 + "/" + $1 }
            }
            let partialNSString = partial as NSString
            let parent = partialNSString.deletingLastPathComponent
            guard parent != partial else { return path }   // "/" itself failed: give up quietly
            tail.append(partialNSString.lastPathComponent)
            partial = parent
        }
    }

    private static func usageError(_ problem: String) -> Never {
        FileHandle.standardError.write("LitDoc: \(problem)\n\(usage)\n".data(using: .utf8)!)
        exit(64)
    }

    private func creationError(_ dir: String) -> Never {
        FileHandle.standardError.write("LitDoc: cannot create \(dir)\n".data(using: .utf8)!)
        exit(73)
    }
}
