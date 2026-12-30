import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Assets/Eric.icon/Assets")
let marks = ["Display", "Signal"].map {
    NSImage(contentsOf: assets.appendingPathComponent("\($0).svg"))!
}

func color(_ value: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 255) / 255,
            blue: CGFloat(value & 255) / 255, alpha: 1)
}

func plate(_ rect: NSRect, _ radius: CGFloat, _ colors: [Int], angle: CGFloat = 90) {
    let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    NSGradient(colors: colors.map(color))!.draw(in: shape, angle: angle)
}

func drawDrive() {
    let body = NSRect(x: 148, y: 68, width: 728, height: 882)
    let shadow = NSShadow()
    shadow.shadowBlurRadius = 26
    shadow.shadowOffset = NSSize(width: 0, height: -17)
    shadow.shadowColor = .black.withAlphaComponent(0.35)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    color(0x22344c).setFill()
    NSBezierPath(roundedRect: body, xRadius: 100, yRadius: 100).fill()
    NSGraphicsContext.restoreGraphicsState()
    plate(body, 100, [0x65738a, 0xf4faff, 0x99a9be, 0xe5edf9, 0x8191a9, 0x455268], angle: 0)
    plate(NSRect(x: 148, y: 160, width: 728, height: 796), 100,
          [0x233354, 0xc8deff, 0xf8ffff, 0x8699b5, 0xd9edff, 0x435271], angle: 12)
    plate(NSRect(x: 161, y: 173, width: 702, height: 770), 89, [0x09236a, 0x0678c6, 0xc4fcff])
    plate(NSRect(x: 168, y: 181, width: 688, height: 752), 82, [0x1030b3, 0x0768d5, 0x11cdef])
    NSGraphicsContext.saveGraphicsState()
    shadow.shadowOffset = NSSize(width: 0, height: -8)
    shadow.shadowBlurRadius = 14
    shadow.shadowColor = color(0x083784).withAlphaComponent(0.36)
    shadow.set()
    for mark in marks {
        mark.draw(in: NSRect(x: 148, y: 180, width: 728, height: 728))
    }
    NSGraphicsContext.restoreGraphicsState()
    plate(NSRect(x: 650, y: 94, width: 106, height: 38), 19, [0xe4f5ff, 0x263951])
    plate(NSRect(x: 655, y: 99, width: 96, height: 28), 14, [0x004985, 0x06274e])
    plate(NSRect(x: 662, y: 104, width: 82, height: 18), 9, [0x4df7ff, 0xe9ffff])
}

try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        drawDrive()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let file = output.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: file)
    }
}
