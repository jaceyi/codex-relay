import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// ICNS chunks store their total byte length (including the header) in network order.
func chunk(_ tag: String, _ payload: Data) -> Data {
    var length = UInt32(payload.count + 8).bigEndian
    return Data(tag.utf8) + withUnsafeBytes(of: &length) { Data($0) } + payload
}

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let sizes = [(16, "icp4"), (32, "icp5"), (64, "icp6"),
             (128, "ic07"), (256, "ic08"), (512, "ic09")]
var entries = Data()
for (pixels, tag) in sizes {
    let context = CGContext(data: nil, width: pixels, height: pixels,
                            bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let side = CGFloat(pixels)
    context.translateBy(x: 0, y: side)
    context.scaleBy(x: 1, y: -1)
    RelayIcon.draw(in: context, side: side)

    let png = NSMutableData()
    let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(destination))
    entries.append(chunk(tag, png as Data))
}
try chunk("icns", entries).write(to: output)
