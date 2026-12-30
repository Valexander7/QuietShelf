// QuietShelf's icon is drawn at each output resolution, with no external assets.
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func tint(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func baseShape() -> NSBezierPath {
    let shape = NSBezierPath()
    shape.move(to: NSPoint(x: 512, y: 924))
    for i in 0..<4 {
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            switch i {
            case 0: return NSPoint(x: x, y: y)
            case 1: return NSPoint(x: y, y: 1024 - x)
            case 2: return NSPoint(x: 1024 - x, y: 1024 - y)
            default: return NSPoint(x: 1024 - y, y: x)
            }
        }
        shape.line(to: point(656, 924))
        shape.curve(to: point(868, 868), controlPoint1: point(771, 924), controlPoint2: point(825, 911))
        shape.curve(to: point(924, 656), controlPoint1: point(911, 825), controlPoint2: point(924, 771))
    }
    shape.close()
    return shape
}

func paint(_ shape: NSBezierPath, top: Int, bottom: Int, depth: CGFloat, rim: CGFloat) {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -depth)
    shadow.shadowBlurRadius = depth * 1.6
    shadow.shadowColor = tint(0x090F32, 0.32)
    shadow.set()
    tint(bottom).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: tint(top), ending: tint(bottom))!.draw(in: shape, angle: -80)
    if rim > 0 {
        shape.lineWidth = rim
        tint(0xFFFFFF, 0.24).setStroke()
        shape.stroke()
    }
}

func render(_ pixels: Int) throws -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                                  bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let scale = CGFloat(pixels) / 1024
    let transform = NSAffineTransform()
    transform.scale(by: scale)
    transform.concat()
    let small = pixels <= 32
    paint(baseShape(), top: 0x4C6CF1, bottom: 0x20216D, depth: 12 * scale, rim: small ? 0 : 3)
    let colors = [(0xADF3FF, 0x55C8F7), (0xFFF1C5, 0xFFC387), (0xC7FFE8, 0x6FDECD)]
    for (index, pair) in colors.enumerated() {
        let size: CGFloat = small ? 128 : 150
        let center = 512 + CGFloat(index - 1) * (small ? 192 : 182)
        let frame = NSRect(x: center - size / 2, y: small ? 512 : 482, width: size, height: size)
        let tile = NSBezierPath(roundedRect: frame, xRadius: 38, yRadius: 38)
        paint(tile, top: pair.0, bottom: pair.1, depth: 11 * scale, rim: small ? 0 : 3)
    }
    let rect = small ? NSRect(x: 192, y: 384, width: 640, height: 64)
                     : NSRect(x: 210, y: 386, width: 604, height: 60)
    let shelf = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
    paint(shelf, top: 0xFFFFFC, bottom: 0xF7F3EC, depth: 12 * scale, rim: 0)
    return bitmap.representation(using: .png, properties: [:])!
}

for points in [16, 32, 128, 256, 512] {
    for density in [1, 2] {
        let name = "icon_\(points)x\(points)\(density == 2 ? "@2x" : "").png"
        try render(points * density).write(to: output.appendingPathComponent(name))
    }
}
