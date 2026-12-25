import AppKit
import IOSurface
import SwiftUI

/// The Chimera family's sign on an LED dot matrix: three triangles around a lit node. Here the left one is purple, because it happens to
/// be a play button. (scripts/make-icons.swift draws the app's icon from the same rows and colors.)
enum Sign {
    struct Dot { let x: Int; let y: Int; let node: Bool; let color: NSColor }

    static let columns = 18, rows = 14

    static let mark = dots([
        "......######......",
        ".....########.....",
        ".....########.....",
        "......######......",
        "......######......",
        ".......####.......",
        ".pp.....##.....##.",
        "ppppp........#####",
        "pppppp..oo..######",
        "ppppppp.oo.#######",
        "ppppppp....#######",
        "pppppp......######",
        "ppppp........#####",
        ".pp............##.",
    ])

    /// What the board shows while files are held over the window.
    static let arrow = dots([
        "........pp........",
        "........pp........",
        "........pp........",
        "........pp........",
        "....p...pp...p....",
        "....pp..pp..pp....",
        "....pppppppppp....",
        ".....pppppppp.....",
        "......pppppp......",
        ".......pppp.......",
        "........pp........",
        "..................",
        "..##############..",
        "..##############..",
    ])

    /// The light on the dots falls from the top left.
    private static func dots(_ rows: [String]) -> [Dot] {
        func along(_ x: Int, _ y: Int) -> Double { 0.630 * (Double(x) + 0.5) + 0.777 * (Double(y) + 0.5) }
        let cells = rows.enumerated().flatMap { y, row in row.enumerated().compactMap { x, c in c == "." ? nil : (x: x, y: y, kind: c) } }
        func light(_ kinds: String, _ x: Int, _ y: Int) -> Double {
            let all = cells.filter { kinds.contains($0.kind) }.map { along($0.x, $0.y) }, lo = all.min() ?? 0, hi = all.max() ?? 1
            return (along(x, y) - lo) / max(1e-9, hi - lo)
        }
        return cells.map { c in
            switch c.kind {
            case "o": return Dot(x: c.x, y: c.y, node: true, color: Theme.hex(0xC9A6FF))
            case "p": return Dot(x: c.x, y: c.y, node: false, color: mix(0xCDB0FF, 0x8455DC, light("p", c.x, c.y)))
            default: return Dot(x: c.x, y: c.y, node: false, color: mix(0xE6E8EB, 0x898E93, light("#p", c.x, c.y)))
            }
        }
    }

    /// Between two colors, mixed as light is.
    private static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> NSColor {
        func part(_ shift: UInt32) -> CGFloat {
            func linear(_ h: UInt32) -> Double { let c = Double(h >> shift & 255) / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            let l = linear(a) + (linear(b) - linear(a)) * t
            return CGFloat(l <= 0.0031308 ? l * 12.92 : 1.055 * pow(l, 1 / 2.4) - 0.055)
        }
        return NSColor(srgbRed: part(16), green: part(8), blue: part(0), alpha: 1)
    }

    /// Draws dots into a flipped context, `pitch` apart, the first one's cell at `origin`.
    static func draw(_ dots: [Dot], _ c: CGContext, at origin: CGPoint, pitch p: CGFloat) {
        func circle(_ d: Dot, _ size: CGFloat) -> CGRect { CGRect(x: origin.x + (CGFloat(d.x) + 0.5) * p - size / 2, y: origin.y + (CGFloat(d.y) + 0.5) * p - size / 2, width: size, height: size) }
        for d in dots where !d.node { c.setFillColor(d.color.cgColor); c.fillEllipse(in: circle(d, 0.78 * p)) }
        let node = dots.filter(\.node)
        guard let color = node.first?.color else { return }
        c.saveGState()
        c.setShadow(offset: .zero, blur: 1.5 * p * (c.ctm.a), color: color.cgColor)
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        c.setFillColor(color.cgColor)
        for d in node { c.fillEllipse(in: circle(d, 0.78 * p)) }
        c.endTransparencyLayer()
        c.restoreGState()
    }
}

/// The sign by itself, at any size.
struct SignMark: View {
    var pitch: CGFloat = 2
    var body: some View {
        Canvas { g, _ in g.withCGContext { Sign.draw(Sign.mark, $0, at: .zero, pitch: pitch) } }
            .frame(width: CGFloat(Sign.columns) * pitch, height: CGFloat(Sign.rows) * pitch).accessibilityHidden(true)
    }
}

/// The lit node alone, four dots: stands for agents all over the app. The dots flicker when a command comes in, like the lamp on a network socket.
struct AgentNode: View {
    enum State { case on, off, trouble }
    var state = State.on
    var pitch: CGFloat = 5
    /// When something last happened.
    var last: Date?
    @SwiftUI.State private var flickers = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !flickers)) { t in
            // (Plain shapes: a Canvas with a shadow takes 200 MB of graphics memory for a moment, each time it is drawn.)
            let step = Int(t.date.timeIntervalSinceReferenceDate * 14)
            ZStack {
                ForEach(0..<4, id: \.self) { (i: Int) in
                    // Each dot goes dark for a moment now and then.
                    dot.opacity(flickers && (step &* 7 &+ i &* 5 &+ step / 3) % 4 == 0 ? 0.25 : 1)
                        .offset(x: (CGFloat(i % 2) - 0.5) * pitch, y: (CGFloat(i / 2) - 0.5) * pitch)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(-pitch * 1.5).frame(width: pitch * 3, height: pitch * 3).accessibilityHidden(true)
        // Only for a moment: the view wouldn't stop being drawn by itself.
        .task(id: last) {
            let left = 0.9 - (last.map { Date().timeIntervalSince($0) } ?? 1)
            flickers = left > 0
            if left > 0 { try? await Task.sleep(for: .seconds(left)); if !Task.isCancelled { flickers = false } }
        }
    }

    private var dot: some View {
        let color: NSColor = state == .on ? Theme.hex(0xC9A6FF) : (state == .off ? Theme.faint : Theme.warn)
        return Circle().inset(by: pitch * 0.11).fill(color.ui).frame(width: pitch, height: pitch).shadow(color: color.ui.opacity(state == .off ? 0 : 0.75), radius: pitch * 0.6)
    }
}

/// The dot matrix behind the start screen's title. It is made of still pictures that the system moves over one another, so the slow
/// shimmer takes no work from the app.
struct SignBoard: NSViewRepresentable {
    enum Shows { case mark, arrow }
    var shows = Shows.mark
    /// Files are being looked at: the light passes over the board more often.
    var busy = false
    /// Whether anybody can see it. Its pictures are large, and let go when nobody has for a while.
    var seen = true

    func makeNSView(context: Context) -> BoardView { BoardView() }
    func updateNSView(_ v: BoardView, context: Context) { v.show(shows, busy: busy, seen: seen) }

    /// How the board is laid out in a space: how far its dots are apart, and where the sign lies.
    static func fit(_ size: CGSize) -> (pitch: CGFloat, mark: CGRect) {
        let p = min(20, max(12, (size.width / 23.6).rounded(.down))), w = CGFloat(Sign.columns) * p
        return (p, CGRect(x: ((size.width - w) / 2).rounded(), y: max(70, (size.height * 0.165).rounded()), width: w, height: CGFloat(Sign.rows) * p))
    }

    final class BoardView: NSView {
        private let dark = CALayer(), halo = CAGradientLayer(), lamps = CALayer(), sheen = CALayer(), band = CAGradientLayer(), touch = CALayer(), spot = CAGradientLayer()
        private var twinkles: [CALayer] = []
        private var shows = Shows.mark, busy = false, seen = true
        private var drawn: (size: CGSize, scale: CGFloat) = (.zero, 0)
        private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = true
            halo.type = .radial
            halo.colors = [Theme.hex(0x9A6CF0, 0.26).cgColor, Theme.hex(0x9A6CF0, 0.08).cgColor, Theme.hex(0x9A6CF0, 0).cgColor]
            halo.locations = [0, 0.45, 1]
            halo.startPoint = CGPoint(x: 0.5, y: 0.5)
            halo.endPoint = CGPoint(x: 1, y: 1)
            band.colors = [0, 1, 0].map { NSColor.white.withAlphaComponent($0).cgColor }
            // It leans, so it has to be dark well before the layer's sides, or they'd show as a hard edge.
            band.locations = [0.25, 0.5, 0.75]
            band.startPoint = CGPoint(x: 0, y: 0.3)
            band.endPoint = CGPoint(x: 1, y: 0.7)
            sheen.mask = band
            spot.type = .radial
            spot.colors = [NSColor.white.cgColor, NSColor.white.withAlphaComponent(0.35).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
            spot.startPoint = CGPoint(x: 0.5, y: 0.5)
            spot.endPoint = CGPoint(x: 1, y: 1)
            touch.mask = spot
            touch.opacity = 0
            for l in [dark, halo, touch, lamps, sheen] { layer?.addSublayer(l) }
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(motionChanged), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        }
        required init?(coder: NSCoder) { fatalError("made in code") }
        override var isFlipped: Bool { true }

        func show(_ s: Shows, busy b: Bool, seen v: Bool) {
            if seen != v {
                seen = v
                NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(letGo), object: nil)
                if seen { needsLayout = true } else { perform(#selector(letGo), with: nil, afterDelay: Screen.restsAfter) }
            }
            if busy != b { busy = b; animate() }
            guard shows != s else { return }
            shows = s
            guard drawn.scale > 0 else { return }
            let fade = CATransition()
            fade.duration = 0.16
            lamps.add(fade, forKey: "contents")
            sheen.add(fade, forKey: "contents")
            drawLamps()
        }

        // MARK: Drawing

        /// Nobody has seen it for some seconds.
        @objc private func letGo() {
            guard drawn.scale > 0 else { return }
            drawn = (.zero, 0)
            isDark = true
            for l in [dark, touch, lamps, sheen] { l.contents = nil }
        }
        /// It was drawn before, and its pictures were let go.
        private var isDark = false

        override func layout() {
            super.layout()
            let k = window?.backingScaleFactor ?? 2
            guard seen, !isHiddenOrHasHiddenAncestor, bounds.width > 40, bounds.height > 40, drawn.size != bounds.size || drawn.scale != k else { return }
            // While the window is being resized the old pictures move along; new ones are drawn when it is done.
            if inLiveResize, drawn.scale == k {
                let from = SignBoard.fit(drawn.size).mark, to = SignBoard.fit(bounds.size).mark
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                for l in [dark, lamps, sheen, touch] { l.frame = home(l, drawn.size).offsetBy(dx: to.midX - from.midX, dy: to.minY - from.minY) }
                halo.position = CGPoint(x: to.midX, y: to.minY + to.height * 9 / 14)
                CATransaction.commit()
                return
            }
            drawn = (bounds.size, k)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for l in [dark, lamps, sheen, touch] { l.frame = home(l, bounds.size); l.contentsScale = k }
            let (p, m) = SignBoard.fit(bounds.size), c = CGPoint(x: m.minX + 9 * p, y: m.minY + 9 * p)
            halo.frame = CGRect(x: c.x - 9 * p, y: c.y - 9 * p, width: 18 * p, height: 18 * p)
            spot.frame = CGRect(x: 0, y: 0, width: 10 * p, height: 10 * p)
            dark.contents = picture(dark) { g in self.field(g) { a in Theme.hex(0x4A4360, a) } }
            touch.contents = nil
            drawLamps()
            CATransaction.commit()
            // Its lights go on again, softly: they come a moment after the window does.
            if isDark, !still { let t = CATransition(); t.duration = 0.3; layer?.add(t, forKey: "lights") }
            isDark = false
            animate()
        }
        override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); needsLayout = true }
        override func viewDidEndLiveResize() { super.viewDidEndLiveResize(); needsLayout = true }
        override func viewDidUnhide() { super.viewDidUnhide(); needsLayout = true }

        /// Where a picture lies in a board of this size: nothing is lit below the sign, and the lamps are only the sign and its glow.
        private func home(_ l: CALayer, _ size: CGSize) -> CGRect {
            let (p, m) = SignBoard.fit(size)
            return l === lamps ? m.insetBy(dx: -4 * p, dy: -4 * p).integral.intersection(CGRect(origin: .zero, size: size)) : CGRect(x: 0, y: 0, width: size.width, height: min(size.height, m.maxY + 2 * p))
        }
        /// The dots around the pointer. Drawn when it comes for the first time.
        private func glow() -> Any? { picture(touch) { g in self.field(g) { a in Theme.hex(0xA57CF2, a * 0.85) } } }

        /// Drawn right into memory that the display uses too: a CGImage would be copied for that and be there twice.
        private func picture(_ l: CALayer, _ draw: (CGContext) -> Void) -> Any? {
            let r = home(l, bounds.size), k = drawn.scale, w = Int((r.width * k).rounded(.up)), h = Int((r.height * k).rounded(.up))
            guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB), let s = IOSurface(properties: [.width: w, .height: h, .bytesPerElement: 4, .pixelFormat: 0x42475241]) else { return nil }
            s.lock(options: [], seed: nil)
            defer { s.unlock(options: [], seed: nil) }
            guard let g = CGContext(data: s.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: s.bytesPerRow, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
            if let list = space.copyPropertyList() { s.setAttachment(list, forKey: "IOSurfaceColorSpace") }
            g.translateBy(x: 0, y: CGFloat(h))
            g.scaleBy(x: k, y: -k)
            g.translateBy(x: -r.minX, y: -r.minY)
            draw(g)
            return s
        }

        /// The unlit dots: fainter away from the sign, gone behind the window's buttons and under the title.
        private func field(_ g: CGContext, _ color: (CGFloat) -> NSColor) {
            for d in places() { g.setFillColor(color(d.light).cgColor); let s = d.pitch * 0.5; g.fillEllipse(in: CGRect(x: d.at.x - s / 2, y: d.at.y - s / 2, width: s, height: s)) }
        }

        private func places() -> [(at: CGPoint, light: CGFloat, pitch: CGFloat)] {
            let (p, m) = SignBoard.fit(bounds.size), side = Int((m.minX - p * 0.2) / p), above = Int(m.minY / p)
            let lit = Set(Sign.mark.map { $0.y * 100 + $0.x }), c = CGPoint(x: m.midX, y: m.minY + 9 * p)
            var out: [(at: CGPoint, light: CGFloat, pitch: CGFloat)] = []
            for y in -above..<(Sign.rows + 2) {
                for x in -side..<(Sign.columns + side) where !(x >= 0 && y >= 0 && lit.contains(y * 100 + x)) {
                    let at = CGPoint(x: m.minX + (CGFloat(x) + 0.5) * p, y: m.minY + (CGFloat(y) + 0.5) * p)
                    let far = hypot(at.x - c.x, at.y - c.y) / (m.width * 0.95)
                    let top = min(1, max(0, (at.y - 26) / 70)), bottom = min(1, max(0, CGFloat(Sign.rows + 2 - y) / 4))
                    let light = top * bottom * (1 - 0.72 * min(1, far))
                    if light > 0.02 { out.append((at, light, p)) }
                }
            }
            return out
        }

        private func drawLamps() {
            let (p, m) = SignBoard.fit(bounds.size), dots = shows == .mark ? Sign.mark : Sign.arrow
            lamps.contents = picture(lamps) { g in
                // The sign's own unlit places show when it says something else.
                if self.shows != .mark { for d in Sign.mark { let s = p * 0.5; g.setFillColor(Theme.hex(0x4A4360, 0.7).cgColor); g.fillEllipse(in: CGRect(x: m.minX + (CGFloat(d.x) + 0.5) * p - s / 2, y: m.minY + (CGFloat(d.y) + 0.5) * p - s / 2, width: s, height: s)) } }
                Sign.draw(dots, g, at: m.origin, pitch: p)
            }
            sheen.contents = picture(sheen) { g in
                self.field(g) { a in Theme.hex(0x8F63E0, a * 0.8) }
                let s = p * 0.78
                g.setFillColor(NSColor.white.withAlphaComponent(0.42).cgColor)
                for d in dots { g.fillEllipse(in: CGRect(x: m.minX + (CGFloat(d.x) + 0.5) * p - s / 2, y: m.minY + (CGFloat(d.y) + 0.5) * p - s / 2, width: s, height: s)) }
            }
        }

        // MARK: Moving

        @objc private func motionChanged() { animate() }

        private func animate() {
            for l in [band, halo] { l.removeAllAnimations() }
            twinkles.forEach { $0.removeFromSuperlayer() }
            twinkles = []
            band.frame = CGRect(x: -bounds.width * 1.8, y: 0, width: bounds.width * 1.8, height: bounds.height)
            guard !still else { return }

            // A band of light crosses the board and stays away for a while.
            let pass = CABasicAnimation(keyPath: "position.x")
            pass.fromValue = -bounds.width * 0.6
            pass.toValue = bounds.width * 1.6
            pass.duration = busy ? 0.9 : 3.4
            pass.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            let turn = CAAnimationGroup()
            turn.animations = [pass]
            turn.duration = busy ? 1 : 9
            turn.beginTime = CACurrentMediaTime() + (busy ? 0 : 1.2)
            turn.repeatCount = .infinity
            band.add(turn, forKey: "pass")

            let breath = CABasicAnimation(keyPath: "opacity")
            breath.fromValue = 0.65
            breath.toValue = 1
            breath.duration = 3.2
            breath.autoreverses = true
            breath.repeatCount = .infinity
            breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            halo.add(breath, forKey: "breath")

            // Here and there an unlit dot glows up for a moment.
            var random = SystemRandomNumberGenerator()
            for (i, d) in places().filter({ $0.light > 0.3 }).shuffled(using: &random).prefix(12).enumerated() {
                let l = CALayer(), s = d.pitch * 0.5
                l.frame = CGRect(x: d.at.x - s / 2, y: d.at.y - s / 2, width: s, height: s)
                l.cornerRadius = s / 2
                l.backgroundColor = Theme.hex(0xA57CF2).cgColor
                l.opacity = 0
                let glow = CAKeyframeAnimation(keyPath: "opacity")
                glow.values = [0, 0.75, 0, 0]
                glow.keyTimes = [0, 0.12, 0.3, 1]
                glow.duration = 8 + Double(i % 5) * 1.7
                glow.timeOffset = Double(i) * 2.3
                glow.repeatCount = .infinity
                l.add(glow, forKey: "glow")
                layer?.insertSublayer(l, above: dark)
                twinkles.append(l)
            }
        }

        // MARK: The pointer lights the dots around it

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseMoved(with e: NSEvent) {
            if touch.contents == nil { touch.contents = glow() }
            let q = convert(e.locationInWindow, from: nil)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            spot.position = q
            CATransaction.commit()
            if touch.opacity == 0 { touch.opacity = 1 }
        }
        override func mouseExited(with e: NSEvent) { touch.opacity = 0 }
        // The board is only to look at: what lies on it gets the clicks.
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }
}
