import AppKit

/// Pointers that say what a drag on the picture would do. Drawn like the Mac's own: black with a white rim.
@MainActor
enum StageCursor {
    private static var made: [String: NSCursor] = [:]

    private static func cursor(_ key: String, _ size: CGFloat = 26, hot: NSPoint? = nil, _ draw: @escaping (NSRect) -> Void) -> NSCursor {
        if let c = made[key] { return c }
        let i = NSImage(size: NSSize(width: size, height: size), flipped: true) { draw($0); return true }
        let c = NSCursor(image: i, hotSpot: hot ?? NSPoint(x: size / 2, y: size / 2))
        made[key] = c
        return c
    }

    /// Fills a shape black over a white rim, with the soft shadow pointers have.
    private static func ink(_ p: NSBezierPath, line: CGFloat = 0) {
        NSGraphicsContext.saveGraphicsState()
        let s = NSShadow()
        s.shadowColor = .black.withAlphaComponent(0.35); s.shadowBlurRadius = 1.5; s.shadowOffset = NSSize(width: 0, height: -0.6)
        s.set()
        NSColor.white.set()
        p.lineJoinStyle = .round; p.lineCapStyle = .round
        p.lineWidth = line + 2.4
        p.stroke()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.set()
        if line > 0 { p.lineWidth = line; p.stroke() } else { p.fill() }
    }

    /// Steps of 7.5°, so there are few pictures to make.
    private static func step(_ angle: Double, _ period: Double) -> Double {
        var a = (angle * 180 / .pi / 7.5).rounded() * 7.5
        a = a.truncatingRemainder(dividingBy: period)
        return a < 0 ? a + period : a
    }

    /// A double arrow along a direction (radians).
    static func resize(_ angle: Double) -> NSCursor {
        let a = step(angle, 180)
        return cursor("resize \(a)") { r in
            let p = NSBezierPath()
            for s in [1.0, -1.0] {
                p.move(to: NSPoint(x: s * 9, y: 0)); p.line(to: NSPoint(x: s * 4.2, y: -4)); p.line(to: NSPoint(x: s * 4.2, y: -1.1)); p.line(to: NSPoint(x: 0, y: -1.1))
                p.line(to: NSPoint(x: 0, y: 1.1)); p.line(to: NSPoint(x: s * 4.2, y: 1.1)); p.line(to: NSPoint(x: s * 4.2, y: 4)); p.close()
            }
            turn(p, a, r)
            ink(p)
        }
    }

    /// A bent double arrow, for turning at a corner that lies in this direction from the middle.
    static func turning(_ angle: Double) -> NSCursor {
        let a = step(angle, 360)
        return cursor("turn \(a)", 28) { r in
            let bend = NSBezierPath()
            bend.appendArc(withCenter: NSPoint(x: -7, y: 0), radius: 10, startAngle: -42, endAngle: 42)
            let heads = NSBezierPath()
            for s in [1.0, -1.0] {
                // Where the bend ends, and where it is heading there.
                let t = s * 42 * Double.pi / 180, c = NSPoint(x: -7 + 10 * cos(t), y: 10 * sin(t)), d = NSPoint(x: -s * sin(t), y: s * cos(t))
                heads.move(to: NSPoint(x: c.x + d.x * 4.6, y: c.y + d.y * 4.6))
                heads.line(to: NSPoint(x: c.x - d.y * 3.8, y: c.y + d.x * 3.8)); heads.line(to: NSPoint(x: c.x + d.y * 3.8, y: c.y - d.x * 3.8)); heads.close()
            }
            turn(bend, a, r); turn(heads, a, r)
            ink(bend, line: 2)
            ink(heads)
            // The rim of the heads crossed the bend: once more on top.
            NSColor.black.set(); bend.lineWidth = 2; bend.stroke()
        }
    }

    private static func turn(_ p: NSBezierPath, _ degrees: Double, _ r: NSRect) {
        var t = AffineTransform(translationByX: r.midX, byY: r.midY)
        t.rotate(byDegrees: degrees)
        p.transform(using: t)
    }

    /// The anchor: a ring with a cross.
    static let anchor = cursor("anchor") { r in
        let p = NSBezierPath(ovalIn: NSRect(x: r.midX - 4, y: r.midY - 4, width: 8, height: 8))
        for (x, y) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1)] { p.move(to: NSPoint(x: r.midX + x * 4, y: r.midY + y * 4)); p.line(to: NSPoint(x: r.midX + x * 8, y: r.midY + y * 8)) }
        ink(p, line: 1.4)
    }

    /// Cross hairs for drawing.
    static let cross = cursor("cross") { r in
        let p = NSBezierPath()
        for (x, y) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1)] { p.move(to: NSPoint(x: r.midX + x * 2.5, y: r.midY + y * 2.5)); p.line(to: NSPoint(x: r.midX + x * 9, y: r.midY + y * 9)) }
        ink(p, line: 1.2)
    }

    /// A pen; with a sign when a click would add, remove, close or bend something.
    enum Pen: String { case plain, add, remove, close, bend }
    static func pen(_ what: Pen) -> NSCursor {
        cursor("pen \(what)", 28, hot: NSPoint(x: 5, y: 5)) { _ in
            let p = NSBezierPath()
            // The nib points to the top left.
            p.move(to: NSPoint(x: 5, y: 5)); p.line(to: NSPoint(x: 14.5, y: 8)); p.line(to: NSPoint(x: 18, y: 15)); p.line(to: NSPoint(x: 15, y: 18)); p.line(to: NSPoint(x: 8, y: 14.5)); p.close()
            ink(p)
            NSColor.white.set()
            let slit = NSBezierPath()
            slit.move(to: NSPoint(x: 6.4, y: 6.4)); slit.line(to: NSPoint(x: 11.2, y: 11.2)); slit.lineWidth = 1; slit.stroke()
            NSBezierPath(ovalIn: NSRect(x: 10.4, y: 10.4, width: 2.6, height: 2.6)).fill()
            let b = NSBezierPath(), c = NSPoint(x: 21.5, y: 8)
            switch what {
            case .plain: return
            case .add: b.move(to: NSPoint(x: c.x - 3, y: c.y)); b.line(to: NSPoint(x: c.x + 3, y: c.y)); b.move(to: NSPoint(x: c.x, y: c.y - 3)); b.line(to: NSPoint(x: c.x, y: c.y + 3))
            case .remove: b.move(to: NSPoint(x: c.x - 3, y: c.y)); b.line(to: NSPoint(x: c.x + 3, y: c.y))
            case .close: b.appendOval(in: NSRect(x: c.x - 2.8, y: c.y - 2.8, width: 5.6, height: 5.6))
            case .bend: b.move(to: NSPoint(x: c.x - 3.2, y: c.y + 2.4)); b.curve(to: NSPoint(x: c.x + 3.2, y: c.y + 2.4), controlPoint1: NSPoint(x: c.x - 2, y: c.y - 4), controlPoint2: NSPoint(x: c.x + 2, y: c.y - 4))
            }
            ink(b, line: 1.3)
        }
    }

    /// The arrow with a small plus: a click adds something here.
    static let add = cursor("add", 28, hot: NSPoint(x: 5, y: 4)) { _ in
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 5, y: 4)); p.line(to: NSPoint(x: 5, y: 17)); p.line(to: NSPoint(x: 8.2, y: 14.2)); p.line(to: NSPoint(x: 10.4, y: 19)); p.line(to: NSPoint(x: 12.6, y: 18)); p.line(to: NSPoint(x: 10.4, y: 13.3)); p.line(to: NSPoint(x: 14.4, y: 13)); p.close()
        ink(p)
        let b = NSBezierPath()
        b.move(to: NSPoint(x: 16, y: 7)); b.line(to: NSPoint(x: 22, y: 7)); b.move(to: NSPoint(x: 19, y: 4)); b.line(to: NSPoint(x: 19, y: 10))
        ink(b, line: 1.3)
    }

    /// Nothing: the loupe takes the pointer's place.
    static let none = cursor("none", 8) { _ in }
}
