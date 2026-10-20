// LitDoc — PNG optimiser + PDF compressor as a menu-bar app (PLAN.md §1).
// Parse launch arguments, open the log, then either run the one-shot --optimise-copy mode or
// the app loop (which starts the FolderWatcher when --watch is given; job J02).
// Cards/menu bar arrive with later jobs.

import AppKit

let config = Config.parse(CommandLine.arguments)  // exits 0/64/66 for --help/--print-config/errors

// Hidden child mode (audit B04): run the PDF render check on two files and print one
// machine-readable line (see RenderCheck.childLine). The PDF pipeline spawns THIS binary
// with exactly these two arguments and enforces --gs-timeout from outside — a slow page
// cannot hold the queue, and a killed child fails nothing on its own. No log file, no
// filesystem setup, no app loop.
if let check = config.renderCheck {
    print(RenderCheck.childLine(original: check.original, candidate: check.candidate))
    exit(0)
}

// One-shot mode (--optimise-copy, job J02): optimise a copy into --optimized-dir, print the
// result path, exit. No app loop, no watching, no pasteboard.
if let source = config.optimiseCopy {
    config.prepareFilesystem()
    Log.open(path: config.logFile)
    PNGOptimizer.removeStaleTempCopies(in: config.optimizedDir)   // audit A02: startup sweep
    let outcome = PNGOptimizer(config: config)
        .optimiseSync(path: source, mode: .copy(to: config.optimizedDir, forDrop: false))
    switch outcome {
    case .optimised(_, _, let output), .alreadyOptimal(let output, _):
        print(output)
        exit(0)
    case .failed(let message):
        FileHandle.standardError.write("LitDoc: \(message)\n".data(using: .utf8)!)
        exit(1)
    case .retry:
        // Unreachable in copy mode (the changed-source guard runs in folder mode only); the
        // switch must still be exhaustive.
        FileHandle.standardError.write("LitDoc: unexpected retry in copy mode\n".data(using: .utf8)!)
        exit(1)
    }
}

// One-shot mode (--compress-pdf, job J06): compress a copy into the PDF output folder
// (--pdf-dir, else --optimized-dir), print the copy's path, DPI and render-check result,
// exit. No app loop, no watching, no pasteboard — and no Settings store: the output folder
// comes straight from the command line, so nothing reads or writes settings.json.
if let source = config.compressPdf {
    config.prepareFilesystem()
    Log.open(path: config.logFile)
    let outputDir = config.pdfDir ?? config.optimizedDir
    PNGOptimizer.removeStaleTempCopies(in: outputDir)
    let compressor = PDFCompressor(config: config, pdfOutput: { outputDir })
    let outcome = compressor.compressSync(path: source)
    switch outcome {
    case .compressed(_, _, let dpi, let output, let warning):
        let check = warning.map { "warning \($0)" } ?? "ok"
        print("\(output) dpi=\(dpi) check=\(check)")
        exit(0)
    case .alreadyOptimal(let original, _, let dpi):
        print("\(original) already optimal dpi=\(dpi)")
        exit(0)
    case .alreadyOptimalCopy(_, let output, let dpi):
        // Not reachable one-shot (received files only come through the drop zone); kept
        // for exhaustiveness — the copy exists and carries the marker like any other.
        print("\(output) already optimal dpi=\(dpi)")
        exit(0)
    case .failed(let message):
        FileHandle.standardError.write("LitDoc: \(message)\n".data(using: .utf8)!)
        exit(1)
    }
}

config.prepareFilesystem()
Log.open(path: config.logFile)
SingleInstance.take(config: config)   // one LitDoc per cache dir (J07): exit 75 if taken;
                                       // J16: a BY-HAND second launch first asks the
                                       // running one to open its Settings window
// J11: the settings store (settings.json, or the command-line overrides) — loaded only
// AFTER the lock is ours, so an instance that is about to exit 75 never reads, writes or
// renames the file. Command-line mode (--watch/--optimized-dir) does not touch it at all.
let settings = Settings(config: config)
// Audit A02 sweep — only AFTER the lock is ours (J10 round 2): a second instance that is
// about to exit 75 must remove nothing, least of all a temp the running one is publishing.
// Only temps over ten minutes old go anyway; see removeStaleTempCopies. J11: the sweep
// targets the store's PNG output (the folder copies land in).
PNGOptimizer.removeStaleTempCopies(in: settings.pngOutput)
// J06: the sweep targets the PDF output folder too (same temp files, same rule).
if Config.resolving(settings.pdfOutput) != Config.resolving(settings.pngOutput) {
    PNGOptimizer.removeStaleTempCopies(in: settings.pdfOutput)
}
// J19: sweep stale receive folders — a crash or SIGTERM mid-receive would otherwise leave
// a received-… folder under <cache>/work/ forever (§5.5: nothing stays in the cache). Only
// folders older than ten minutes go: a fresh one belongs to a drop in progress.
DropZone.removeStaleReceiveFolders(in: config.cacheDir)

let app = NSApplication.shared
app.setActivationPolicy(.accessory)  // no Dock icon; Info.plist has LSUIElement too
let delegate = AppDelegate(config: config, settings: settings)
app.delegate = delegate
delegate.installSignalHandlers()
app.run()
