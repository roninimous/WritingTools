import AppKit

/// Menu bar icon: a small typewriter with a sparkle, matching the app icon.
/// Drawn as a template image so macOS tints it for light/dark menu bars and
/// the highlighted state, and stays crisp at any scale.
enum MenuBarIcon {
    static let image: NSImage = {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            draw()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Writing Tools"
        return image
    }()

    /// Draws in an 18×18 pt space, origin bottom-left.
    static func draw() {
        NSColor.black.setFill()
        NSColor.black.setStroke()

        // Paper sticking out of the typewriter, with two lines of text.
        let paper = NSBezierPath(roundedRect: NSRect(x: 4, y: 9.2, width: 7.6, height: 6.9), xRadius: 1.1, yRadius: 1.1)
        paper.lineWidth = 1.3
        paper.stroke()
        for (y, width) in [(13.6, 4.2), (11.6, 3.0)] {
            let line = NSBezierPath()
            line.move(to: NSPoint(x: 5.7, y: y))
            line.line(to: NSPoint(x: 5.7 + width, y: y))
            line.lineWidth = 1.2
            line.lineCapStyle = .round
            line.stroke()
        }

        // Roller (platen) the paper feeds into, then the typewriter body.
        NSBezierPath(roundedRect: NSRect(x: 1.6, y: 8.5, width: 14.8, height: 1.7), xRadius: 0.85, yRadius: 0.85).fill()
        NSBezierPath(roundedRect: NSRect(x: 1, y: 1, width: 16, height: 6.7), xRadius: 2.1, yRadius: 2.1).fill()

        // Keys and space bar, cut out of the body.
        guard let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        context.compositingOperation = .destinationOut
        for x in stride(from: 4.6, through: 13.4, by: 2.93) {
            NSBezierPath(ovalIn: NSRect(x: x - 0.8, y: 4.5, width: 1.6, height: 1.6)).fill()
        }
        NSBezierPath(roundedRect: NSRect(x: 5.4, y: 2.3, width: 7.2, height: 1.3), xRadius: 0.7, yRadius: 0.7).fill()
        context.restoreGraphicsState()

        // Four-point sparkle, top right.
        sparkle(center: NSPoint(x: 14.9, y: 14.6), radius: 3.0).fill()
    }

    private static func sparkle(center c: NSPoint, radius r: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        let pinch = r * 0.22
        let points = [
            NSPoint(x: c.x, y: c.y + r), NSPoint(x: c.x + r, y: c.y),
            NSPoint(x: c.x, y: c.y - r), NSPoint(x: c.x - r, y: c.y)
        ]
        path.move(to: points[0])
        for i in 0..<4 {
            let next = points[(i + 1) % 4]
            // Curve toward the centre between tips for a soft, pinched star.
            let mid = NSPoint(x: (points[i].x + next.x) / 2, y: (points[i].y + next.y) / 2)
            let control = NSPoint(x: c.x + (mid.x - c.x) * (pinch / r), y: c.y + (mid.y - c.y) * (pinch / r))
            path.curve(to: next, controlPoint1: control, controlPoint2: control)
        }
        path.close()
        return path
    }
}
