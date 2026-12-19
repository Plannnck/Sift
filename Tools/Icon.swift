import AppKit

// Draw at each target size so the same mark stays crisp in Finder and Spotlight.
func writeIcon(_ dimension: Int, _ scale: Int, to folder: URL) throws {
    let n = dimension * scale
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = graphics
    let context = graphics.cgContext
    context.scaleBy(x: CGFloat(n)/1024, y: CGFloat(n)/1024)
    let tile = NSBezierPath(roundedRect: CGRect(x: 94, y: 94, width: 836, height: 836), xRadius: 196, yRadius: 196)
    context.saveGState()
    context.setShadow(offset: .init(width: 0, height: -15), blur: 26, color: NSColor.black.withAlphaComponent(0.22).cgColor)
    NSColor.white.setFill()
    tile.fill()
    context.restoreGState()
    tile.addClip()
    let deep = NSColor(srgbRed: 0.012, green: 0.26, blue: 0.34, alpha: 1)
    let soft = NSColor(srgbRed: 0.14, green: 0.78, blue: 0.65, alpha: 1)
    NSGradient(starting: soft, ending: deep)!.draw(in: tile, angle: -62)
    for i in 0..<3 {
        let wash = NSBezierPath()
        let dy = CGFloat(i * 86)
        wash.move(to: .init(x: 0, y: 510 - dy))
        wash.curve(to: .init(x: 1024, y: 604 - dy), controlPoint1: .init(x: 408, y: 218 - dy),
                   controlPoint2: .init(x: 653, y: 612 - dy))
        wash.line(to: .init(x: 1024, y: 0))
        wash.line(to: .zero)
        wash.close()
        NSColor(srgbRed: 0.31, green: 0.97, blue: 0.84, alpha: 0.105).setFill()
        wash.fill()
    }
    func sparkle(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        context.saveGState()
        context.translateBy(x: x, y: y)
        context.scaleBy(x: width, y: height)
        let p = NSBezierPath()
        p.move(to: .init(x: 0, y: 1))
        for i in 0..<4 {
            let angle = CGFloat(i) * .pi / 2
            func point(_ a: CGFloat, _ b: CGFloat) -> CGPoint {
                .init(x: a * cos(angle) + b * sin(angle), y: -a * sin(angle) + b * cos(angle))
            }
            p.curve(to: point(1, 0), controlPoint1: point(0.16, 0.19), controlPoint2: point(0.21, 0.15))
        }
        p.close()
        NSColor.white.set()
        p.lineJoinStyle = .round
        p.lineWidth = 0.105
        p.fill()
        p.stroke()
        context.restoreGState()
    }
    sparkle(584, 427, 215, 238)
    sparkle(330, 604, 107, 120)
    sparkle(540, 752, 61, 69)
    NSColor.white.withAlphaComponent(0.23).setStroke()
    tile.lineWidth = 9
    tile.stroke()
    let suffix = scale == 2 ? "@2x" : ""
    try bitmap.representation(using: .png, properties: [:])!
        .write(to: folder.appending(path: "icon_\(dimension)x\(dimension)\(suffix).png"))
}

let output = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 { try writeIcon(size, scale, to: output) }
}
