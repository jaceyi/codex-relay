import CoreGraphics

// Draw in a top-left-origin square. Both the Finder icon and the window mark use this artwork.
enum RelayIcon {
    static func draw(in c: CGContext, side: CGFloat) {
        c.saveGState()
        defer { c.restoreGState() }
        c.scaleBy(x: side / 128, y: side / 128)
        func color(_ rgb: UInt32, alpha: CGFloat = 1) -> CGColor {
            CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                    green: CGFloat((rgb >> 8) & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: alpha)
        }
        func polygon(_ points: [(CGFloat, CGFloat)]) -> CGPath {
            let p = CGMutablePath()
            for (index, point) in points.enumerated() {
                let pt = CGPoint(x: point.0, y: point.1)
                if index == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            p.closeSubpath()
            return p
        }
        func gradient(_ shape: CGPath, _ colors: [UInt32], from: CGPoint, to: CGPoint) {
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            let gradient = CGGradient(colorsSpace: space, colors: colors.map { color($0) } as CFArray, locations: nil)!
            c.saveGState()
            c.addPath(shape)
            c.clip()
            c.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            c.restoreGState()
        }

        let plate = CGPath(roundedRect: CGRect(x: 8, y: 7, width: 112, height: 112), cornerWidth: 25, cornerHeight: 25, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: 1.6), blur: 2.3, color: color(0x071520, alpha: 0.35))
        c.addPath(plate); c.setFillColor(color(0x102236)); c.fillPath()
        c.restoreGState()
        gradient(plate, [0x364759, 0x142333, 0x0A131F], from: CGPoint(x: 29, y: 6), to: CGPoint(x: 88, y: 115))
        c.addPath(plate); c.setStrokeColor(color(0x708799, alpha: 0.65)); c.setLineWidth(0.8); c.strokePath()

        // Two separated pieces form a forward-leaning R. The lower stroke doubles as a signal arrow.
        let upper = polygon([(37,35),(80,35),(96,49),(88,64),(76,73),(55,73),(46,93),
                             (29,93),(45,58),(73,58),(79,53),(74,48),(31,48)])
        gradient(upper, [0xFFFFFF, 0xD8F2F7, 0x94BFCB], from: CGPoint(x: 49, y: 34), to: CGPoint(x: 71, y: 94))
        let leg = polygon([(61,77),(79,77),(94,93),(73,93)])
        gradient(leg, [0x8AFFF5, 0x32DDDB, 0x1BA6DC], from: CGPoint(x: 64,y: 76), to: CGPoint(x: 92,y: 95))
    }
}
