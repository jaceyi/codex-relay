import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func writeIcon(pixels: Int, to url: URL) {
    let context = CGContext(data: nil, width: pixels, height: pixels,
                            bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let side = CGFloat(pixels)
    context.translateBy(x: 0, y: side)
    context.scaleBy(x: 1, y: -1)
    RelayIcon.draw(in: context, side: side)

    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(destination))
}

for points in [16, 32, 128, 256, 512] {
    let base = "icon_\(points)x\(points)"
    writeIcon(pixels: points, to: output.appendingPathComponent(base + ".png"))
    writeIcon(pixels: points * 2, to: output.appendingPathComponent(base + "@2x.png"))
}
