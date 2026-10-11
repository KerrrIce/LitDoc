// Cloppy — PNG optimiser + PDF compressor as a menu-bar app (PLAN.md §1).
// Job J01 is only the skeleton: parse launch arguments, open the log, run the app loop.
// No watching, optimising or UI yet; later jobs hang off Config and Log from here.

import AppKit

let config = Config.parse(CommandLine.arguments)  // exits 0/64/66 for --help/--print-config/errors
config.prepareFilesystem()
Log.open(path: config.logFile)

let app = NSApplication.shared
app.setActivationPolicy(.accessory)  // no Dock icon; Info.plist has LSUIElement too
let delegate = AppDelegate(config: config)
app.delegate = delegate
delegate.installSignalHandlers()
app.run()
