import AppKit

// Finder measures icon positions from the top left, in points.
let size = NSSize(width: 580, height: 290)
let blue = NSColor.systemBlue
let image = NSImage(size: size)
for scale in [1, 2] {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale,
                                  pixelsHigh: Int(size.height) * scale, bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = size
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let canvas = NSRect(origin: .zero, size: size)
    NSGradient(starting: NSColor(srgbRed: 0.74, green: 0.88, blue: 1, alpha: 1),
               ending: .white)!.draw(in: canvas, angle: -90)
    let wave = NSBezierPath()
    wave.move(to: NSPoint(x: 0, y: 160))
    wave.curve(to: NSPoint(x: 580, y: 263), controlPoint1: NSPoint(x: 164, y: 300),
               controlPoint2: NSPoint(x: 374, y: 144))
    wave.line(to: NSPoint(x: 580, y: 0))
    wave.line(to: .zero)
    wave.close()
    NSGradient(starting: NSColor(srgbRed: 0.77, green: 0.83, blue: 1, alpha: 0.64),
               ending: .white)!.draw(in: wave, angle: -90)

    let destination = NSBezierPath(roundedRect: NSRect(x: 365, y: 88, width: 144, height: 156),
                                   xRadius: 30, yRadius: 30)
    NSColor.white.withAlphaComponent(0.38).setFill()
    destination.fill()
    blue.withAlphaComponent(0.48).setStroke()
    destination.lineWidth = 2
    destination.setLineDash([5, 6], count: 2, phase: 0)
    destination.lineCapStyle = .round
    destination.stroke()

    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 216, y: 180))
    arrow.curve(to: NSPoint(x: 336, y: 180), controlPoint1: NSPoint(x: 256, y: 220),
                controlPoint2: NSPoint(x: 296, y: 220))
    arrow.move(to: NSPoint(x: 316, y: 180))
    arrow.line(to: NSPoint(x: 336, y: 180))
    arrow.line(to: NSPoint(x: 336, y: 200))
    arrow.lineWidth = 4
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    blue.withAlphaComponent(0.78).setStroke()
    arrow.stroke()
    NSGraphicsContext.restoreGraphicsState()
    image.addRepresentation(bitmap)
}
try image.tiffRepresentation!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
