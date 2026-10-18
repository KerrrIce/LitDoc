// LitDoc app icon (option 4 "Light doc", user's choice 2026-10-18), rendered natively per size into an .iconset.
import AppKit
let out = CommandLine.arguments[1]
let S: CGFloat = 1024, M: CGFloat = 100, B = S - 2 * M, R: CGFloat = 0.2237 * B
func hex(_ h: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
let squircle = NSBezierPath(roundedRect: NSRect(x: M, y: M, width: B, height: B), xRadius: R, yRadius: R)
func symbol(_ name: String, _ c: NSPoint, _ h: CGFloat, _ color: NSColor, _ w: NSFont.Weight = .semibold, rotate: CGFloat = 0) {
    let cfg = NSImage.SymbolConfiguration(pointSize: h, weight: w).applying(.init(paletteColors: [color]))
    let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(cfg)!
    let s = img.size, k = h / max(s.width, s.height), ww = s.width * k, hh = s.height * k
    NSGraphicsContext.saveGraphicsState()
    let t = NSAffineTransform(); t.translateX(by: c.x, yBy: c.y); t.rotate(byDegrees: rotate); t.concat()
    img.draw(in: NSRect(x: -ww / 2, y: -hh / 2, width: ww, height: hh))
    NSGraphicsContext.restoreGraphicsState() }
func tile(_ r: NSRect, _ f: NSColor, _ rad: CGFloat) { f.setFill(); NSBezierPath(roundedRect: r, xRadius: rad, yRadius: rad).fill() }
func draw() {
    NSGraphicsContext.saveGraphicsState()
    let sh = NSShadow(); sh.shadowBlurRadius = 28; sh.shadowOffset = NSSize(width: 0, height: -12); sh.shadowColor = NSColor(white: 0, alpha: 0.35); sh.set()
    hex(0x1A8A57).setFill(); squircle.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: hex(0x4FD88A), ending: hex(0x1A8A57))!.draw(in: squircle, angle: -90)
    NSGradient(starting: NSColor(white: 1, alpha: 0.18), ending: NSColor(white: 1, alpha: 0))!.draw(in: squircle, angle: -90)
    tile(NSRect(x: 300, y: 210, width: 360, height: 470), .white, 44)
    symbol("photo", NSPoint(x: 480, y: 520), 150, hex(0x1A8A57, 0.85), .bold)
    tile(NSRect(x: 360, y: 300, width: 240, height: 34), hex(0x1A8A57, 0.35), 17)
    tile(NSRect(x: 360, y: 360, width: 180, height: 34), hex(0x1A8A57, 0.35), 17)
    symbol("leaf.fill", NSPoint(x: 700, y: 640), 330, .white, rotate: -12)
}
func png(_ px: Int, _ path: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current!.imageInterpolation = .high
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / S); t.concat(); draw()
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path)) }
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for (base, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    png(base * scale, "\(out)/icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png") }
print("ok")
