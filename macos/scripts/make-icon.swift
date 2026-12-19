// AI Profiler activity pulse
//   swift macos/scripts/make-icon.swift <output.iconset>
//   iconutil -c icns <output.iconset> -o macos/Resources/AppIcon.icns
//
// Run by macos/scripts/make-icon.sh; the result is committed, so a build does
// not need to draw anything.
import AppKit

let teal = NSColor(srgbRed: 0.035, green: 0.66, blue: 0.65, alpha: 1)
let tealDeep = NSColor(srgbRed: 0.035, green: 0.235, blue: 0.39, alpha: 1)
let cream = NSColor(srgbRed: 0.98, green: 0.965, blue: 0.93, alpha: 1)

/// The pulse, left to right: x as a share of the line's width, y as a share of
/// its half-height (positive is up). Flat, a small bump, then the big beat.
let pulse: [(x: CGFloat, y: CGFloat)] = [
    (0.00, 0), (0.20, 0), (0.28, 0.22), (0.36, -0.18), (0.42, 0),
    (0.52, 0), (0.60, 1.0), (0.70, -0.85), (0.78, 0.30), (0.84, 0), (1.00, 0),
]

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

    let lineWidth = tile.width * 0.68
    let left = tile.midX - lineWidth / 2
    let mid = tile.midY
    let amplitude = tile.height * 0.22
    let path = NSBezierPath()
    path.lineWidth = tile.width * 0.05
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    for (i, point) in pulse.enumerated() {
        let p = CGPoint(x: left + lineWidth * point.x, y: mid + amplitude * point.y)
        if i == 0 { path.move(to: p) } else { path.line(to: p) }
    }
    cream.setStroke()
    path.stroke()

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
