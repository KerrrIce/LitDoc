// Prints every screen's CGDirectDisplayID, frame and visibleFrame (points) — tests/J05.sh
// checks the drop zone sits bottom-right on ITS screen and directly above the card stack's
// top card. Read-only: nothing is moved, nothing is changed.

import AppKit

func rectText(_ rect: NSRect) -> String {
    "\(Int(rect.minX.rounded())),\(Int(rect.minY.rounded())),"
        + "\(Int(rect.width.rounded())),\(Int(rect.height.rounded()))"
}

for screen in NSScreen.screens {
    let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
        .uint32Value ?? 0
    print("screen id=\(id) frame=\(rectText(screen.frame)) visible=\(rectText(screen.visibleFrame))")
}
