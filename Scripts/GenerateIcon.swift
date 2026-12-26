import AppKit

// Deterministic native vector rendering; every icon size is drawn at its own pixel resolution.
let output = CommandLine.arguments.dropFirst().first ?? "dist/AppIcon.iconset"
try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = NSSize(width: pixels, height: pixels)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let context = NSGraphicsContext.current!.cgContext
        context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        let rect = NSRect(x: 92, y: 92, width: 840, height: 840)
        let squircle = NSBezierPath(roundedRect: rect, xRadius: 190, yRadius: 190)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.2); shadow.shadowBlurRadius = 28; shadow.shadowOffset = NSSize(width: 0, height: -12); shadow.set()
        NSColor.systemBlue.setFill(); squircle.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(colors: [NSColor(calibratedRed: 0.20, green: 0.59, blue: 1, alpha: 1), NSColor(calibratedRed: 0.29, green: 0.36, blue: 0.93, alpha: 1), NSColor(calibratedRed: 0.35, green: 0.27, blue: 0.85, alpha: 1)])!.draw(in: squircle, angle: -65)
        NSColor.white.withAlphaComponent(0.2).setStroke(); squircle.lineWidth = 2; squircle.stroke()
        let mark = NSBezierPath(); mark.move(to: NSPoint(x: 290, y: 510)); mark.line(to: NSPoint(x: 438, y: 365)); mark.line(to: NSPoint(x: 745, y: 675))
        mark.lineWidth = 84; mark.lineCapStyle = .round; mark.lineJoinStyle = .round
        let checkShadow = NSShadow(); checkShadow.shadowColor = NSColor(calibratedRed: 0.14, green: 0.20, blue: 0.65, alpha: 0.28); checkShadow.shadowBlurRadius = 10; checkShadow.shadowOffset = NSSize(width: 0, height: -5); checkShadow.set()
        NSColor.white.setStroke(); mark.stroke()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
    }
}
