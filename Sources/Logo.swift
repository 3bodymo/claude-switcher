import AppKit

/// The Beside mark: a six-ray spark in a ring, drawn in a 120-point box.
/// `scripts/render_icon.py` draws the same shapes for the app icon.
enum Logo {
    private static let ink = NSColor(srgbRed: 0.141, green: 0.106, blue: 0.086, alpha: 1)
    private static let cream = NSColor(srgbRed: 0.953, green: 0.902, blue: 0.847, alpha: 1)
    private static let copper = NSColor(srgbRed: 0.69, green: 0.361, blue: 0.188, alpha: 1)

    /// The colored mark, as in the app icon.
    static func badge(size: CGFloat) -> NSImage {
        image(size: size) {
            ink.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 120, height: 120), xRadius: 28, yRadius: 28).fill()
            cream.setStroke()
            let ring = NSBezierPath(ovalIn: NSRect(x: 26, y: 26, width: 68, height: 68))
            ring.lineWidth = 6.5
            ring.stroke()
            copper.setStroke()
            spark(scale: 20 / 9, width: 7 * 9 / 20).stroke()
        }
    }

    /// One-color menu bar icon, so macOS tints it black or white. The spark sits in a ring,
    /// and the ring fills in solid while a Desktop window is open. Both fill the whole square.
    static func menuBar(filled: Bool) -> NSImage {
        let icon = image(size: 18) {
            NSColor.black.set()
            if filled {
                NSBezierPath(ovalIn: NSRect(x: 6, y: 6, width: 108, height: 108)).fill()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                spark(scale: 32 / 9, width: 11 * 9 / 32).stroke()
            } else {
                let ring = NSBezierPath(ovalIn: NSRect(x: 11, y: 11, width: 98, height: 98))
                ring.lineWidth = 10
                ring.stroke()
                spark(scale: 28 / 9, width: 11 * 9 / 28).stroke()
            }
        }
        icon.isTemplate = true
        return icon
    }

    private static func image(size: CGFloat, draw: @escaping () -> Void) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            let scale = NSAffineTransform()
            scale.scale(by: size / 120)
            scale.concat()
            draw()
            return true
        }
    }

    private static func spark(scale: CGFloat, width: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        for ray in 0..<6 {
            let angle = CGFloat(ray) * .pi / 3
            path.move(to: NSPoint(x: 60, y: 60))
            path.line(to: NSPoint(x: 60 + sin(angle) * scale * 9, y: 60 - cos(angle) * scale * 9))
        }
        path.lineWidth = width * scale
        path.lineCapStyle = .round
        return path
    }
}
