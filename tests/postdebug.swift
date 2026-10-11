// Posts one debug command to a running Cloppy (tests/J03.sh): the distributed notification's
// object is the whole command string ("dump", "action 0 restore", …), deliverImmediately so it
// is delivered even while the app is busy. Only works when Cloppy runs with --debug-commands.

import Foundation

let args = CommandLine.arguments
guard args.count >= 2 else {
    FileHandle.standardError.write("usage: postdebug <command word> [words…]\n".data(using: .utf8)!)
    exit(64)
}
let command = args.dropFirst().joined(separator: " ")
DistributedNotificationCenter().postNotificationName(
    Notification.Name("com.lez.cloppy.debug"), object: command, userInfo: nil, deliverImmediately: true
)
