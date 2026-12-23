// Draws the app icon and writes all sizes to the given .iconset folder.
import AppKit

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let size = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let transform = NSAffineTransform()
        transform.scale(by: CGFloat(size) / 1024)
        transform.concat()
        color(0xE4E3DE).setFill()
        NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185).fill()

        // Sound ring: fewer, thicker rays at small sizes to keep it readable.
        let count = size <= 32 ? 16 : size <= 64 ? 28 : 56
        color(0x161617).setStroke()
        if size == 16 {
            let ring = NSBezierPath(ovalIn: NSRect(x: 256, y: 256, width: 512, height: 512))
            ring.lineWidth = 72
            ring.stroke()
        }
        for index in 0..<(size == 16 ? 0 : count) {
            let turn = Double(index) / Double(count)
            let wave = abs(sin(turn * 2 * .pi * 1.5) * 0.6 + sin(turn * 2 * .pi * 5) * 0.4)
            let angle = turn * 2 * .pi, inner = 212 - wave * 34, outer = 226 + wave * 104
            let ray = NSBezierPath()
            ray.lineWidth = size <= 32 ? 44 : size <= 64 ? 26 : 13
            ray.lineCapStyle = .round
            ray.move(to: NSPoint(x: 512 + cos(angle) * inner, y: 512 + sin(angle) * inner))
            ray.line(to: NSPoint(x: 512 + cos(angle) * outer, y: 512 + sin(angle) * outer))
            ray.stroke()
        }
        color(0xFF4B0A).setFill()
        NSBezierPath(ovalIn: NSRect(x: 412, y: 412, width: 200, height: 200)).fill()
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
