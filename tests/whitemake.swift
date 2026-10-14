// An all-white PNG fixture for tests/J06.sh's card-contrast checks (J06 round 2): the
// card's white status text over a white picture is the worst case — a strong dark scrim
// behind the bottom text band must make it readable without eyes measuring it.
//   whitemake <out.png> <width> <height>

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = Array(CommandLine.arguments.dropFirst())
guard args.count == 3, let width = Int(args[1]), let height = Int(args[2]),
      width > 0, height > 0 else {
    FileHandle.standardError.write("usage: whitemake <out.png> <width> <height>\n".data(using: .utf8)!)
    exit(64)
}
let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))   // pure white
context.fill(CGRect(x: 0, y: 0, width: width, height: height))
let image = context.makeImage()!
let url = URL(fileURLWithPath: args[0]) as CFURL
let destination = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else {
    FileHandle.standardError.write("whitemake: write failed\n".data(using: .utf8)!)
    exit(1)
}
