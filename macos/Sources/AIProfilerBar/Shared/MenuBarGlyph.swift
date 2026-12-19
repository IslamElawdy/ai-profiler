import AppKit

/// The app icon's flame graph and spark, drawn small enough for the menu bar:
/// two rows of bars instead of three, since a third row would blur at 16 pt.
/// Template images, so macOS colours them for a light or dark menu bar.
enum MenuBarGlyph {
    static let logo = make(busy: false)
    static let busy = make(busy: true)

    private static func make(busy: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
            NSColor.black.setFill()
            for bar in [NSRect(x: 1, y: 1, width: 14, height: 3),
                        NSRect(x: 1, y: 5.5, width: 7.5, height: 3),
                        NSRect(x: 10, y: 5.5, width: 5, height: 3)] {
                NSBezierPath(roundedRect: bar, xRadius: 0.8, yRadius: 0.8).fill()
            }
            spark(center: CGPoint(x: busy ? 6.5 : 8, y: 12.5), radius: 3.5).fill()
            if busy { spark(center: CGPoint(x: 13, y: 13), radius: 2.2).fill() }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "AI Profiler"
        return image
    }

    /// A four-pointed spark whose sides curve in toward the centre, as in
    /// scripts/make-icon.swift.
    private static func spark(center c: CGPoint, radius r: CGFloat) -> NSBezierPath {
        let tips = [CGPoint(x: c.x, y: c.y + r), CGPoint(x: c.x + r, y: c.y),
                    CGPoint(x: c.x, y: c.y - r), CGPoint(x: c.x - r, y: c.y)]
        let path = NSBezierPath()
        path.move(to: tips[0])
        for i in 1...4 {
            let from = tips[i - 1], to = tips[i % 4]
            path.curve(to: to,
                       controlPoint1: CGPoint(x: from.x + (c.x - from.x) * 2 / 3, y: from.y + (c.y - from.y) * 2 / 3),
                       controlPoint2: CGPoint(x: to.x + (c.x - to.x) * 2 / 3, y: to.y + (c.y - to.y) * 2 / 3))
        }
        path.close()
        return path
    }
}
