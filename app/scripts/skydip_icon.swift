import AppKit

// Draw at each icon size so a source build needs no image service or asset download.
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let pixels = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        let ctx = graphics.cgContext
        ctx.scaleBy(x: CGFloat(pixels) / 128, y: CGFloat(pixels) / 128)
        let tile = NSBezierPath(roundedRect: NSRect(x: 9, y: 9, width: 110, height: 110),
                                xRadius: 26, yRadius: 26)
        let top = NSColor(srgbRed: 0.14, green: 0.79, blue: 0.98, alpha: 1)
        let bottom = NSColor(srgbRed: 0.07, green: 0.18, blue: 0.71, alpha: 1)
        NSGradient(starting: bottom, ending: top)!.draw(in: tile, angle: 72)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.move(to: CGPoint(x: 25, y: 86))
        ctx.addCurve(to: CGPoint(x: 103, y: 86), control1: CGPoint(x: 37, y: 101), control2: CGPoint(x: 91, y: 101))
        ctx.addLine(to: CGPoint(x: 64, y: 34))
        ctx.addLine(to: CGPoint(x: 61, y: 74))
        ctx.closePath()
        ctx.fillPath()
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.72).cgColor)
        ctx.move(to: CGPoint(x: 35, y: 67))
        ctx.addLine(to: CGPoint(x: 54, y: 61))
        ctx.addLine(to: CGPoint(x: 57, y: 38))
        ctx.closePath()
        ctx.fillPath()
        NSGraphicsContext.restoreGraphicsState()
        let file = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(file))
    }
}
