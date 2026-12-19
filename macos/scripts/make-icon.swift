// AI Profiler flame graph with a spark
//   swift macos/scripts/make-icon.swift <output.iconset>
//   iconutil -c icns <output.iconset> -o macos/Resources/AppIcon.icns
//
// Run by macos/scripts/make-icon.sh; the result is committed, so a build does
// not need to draw anything.
import AppKit

let teal = NSColor(srgbRed: 0.035, green: 0.66, blue: 0.65, alpha: 1)
let tealDeep = NSColor(srgbRed: 0.035, green: 0.235, blue: 0.39, alpha: 1)
let cream = NSColor(srgbRed: 0.98, green: 0.965, blue: 0.93, alpha: 1)

let amber = NSColor(srgbRed: 0.98, green: 0.78, blue: 0.46, alpha: 1)

/// The flame graph, in units of a 130-unit tile measured from its bottom-left
/// corner: x, y, width, and the bar's opacity. Each row's bars sit inside the
/// bar below them, the way a profiler stacks a call inside its caller. The menu
/// bar glyph (MenuBarGlyph.swift) draws a two-row version of the same shape.
let bars: [(x: CGFloat, y: CGFloat, w: CGFloat, alpha: CGFloat)] = [
    (22, 24, 86, 1.0),
    (22, 40, 48, 1.0), (74, 40, 34, 0.75),
    (22, 56, 28, 0.75), (54, 56, 16, 0.55), (74, 56, 20, 0.55),
]
let barHeight: CGFloat = 12
/// The spark above the bars: its centre and the reach of each point.
let spark = (x: CGFloat(65), y: CGFloat(94), r: CGFloat(20))

/// A four-pointed spark whose sides curve in toward the centre.
func sparkPath(center c: CGPoint, radius r: CGFloat) -> NSBezierPath {
    let tips = [CGPoint(x: c.x, y: c.y + r), CGPoint(x: c.x + r, y: c.y),
                CGPoint(x: c.x, y: c.y - r), CGPoint(x: c.x - r, y: c.y)]
    let path = NSBezierPath()
    path.move(to: tips[0])
    for i in 1...4 {
        let from = tips[i - 1], to = tips[i % 4]
        // A quadratic curve through the centre, written as the cubic AppKit draws.
        path.curve(to: to,
                   controlPoint1: CGPoint(x: from.x + (c.x - from.x) * 2 / 3, y: from.y + (c.y - from.y) * 2 / 3),
                   controlPoint2: CGPoint(x: to.x + (c.x - to.x) * 2 / 3, y: to.y + (c.y - to.y) * 2 / 3))
    }
    path.close()
    return path
}

func render(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    defer { NSGraphicsContext.restoreGraphicsState() }

    // macOS icons sit inside a margin of about 10% on each side.
    let inset = s * 0.1
    let tile = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let body = NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.2237, yRadius: tile.width * 0.2237)

    NSGraphicsContext.current?.cgContext.setShadow(
        offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03,
        color: NSColor.black.withAlphaComponent(0.3).cgColor)
    NSColor.black.setFill()
    body.fill()
    NSGraphicsContext.current?.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
    NSGradient(starting: teal, ending: tealDeep)!.draw(in: body, angle: -90)

    let unit = tile.width / 130
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: tile.minX + x * unit, y: tile.minY + y * unit)
    }
    for bar in bars {
        let origin = point(bar.x, bar.y)
        let rect = NSRect(x: origin.x, y: origin.y, width: bar.w * unit, height: barHeight * unit)
        cream.withAlphaComponent(bar.alpha).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 3 * unit, yRadius: 3 * unit).fill()
    }
    amber.setFill()
    sparkPath(center: point(spark.x, spark.y), radius: spark.r * unit).fill()

    return rep.representation(using: .png, properties: [:])!
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <output.iconset>\n".utf8))
    exit(2)
}
let dir = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(size: base).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base).png"))
    try render(size: base * 2).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base)@2x.png"))
}
