import EditCore
import EditRender
import SwiftUI

/// The colors of a curve that bends one color channel: what is added above the diagonal, and what below it.
struct ToneColors {
    let up: NSColor, down: NSColor
}

extension ParamSpec {
    var tones: ToneColors? {
        switch id {
        case "red": return ToneColors(up: Theme.hex(0xFF8A84), down: Theme.hex(0x5FCFD2))
        case "green": return ToneColors(up: Theme.hex(0x86DD95), down: Theme.hex(0xE58AD0))
        case "blue": return ToneColors(up: Theme.hex(0x86A8FF), down: Theme.hex(0xDDCB74))
        default: return nil
        }
    }
    /// What a curve is drawn in. A straight one changes nothing yet: it is quiet.
    func toneInk(_ changed: Bool) -> NSColor { tones?.up.faded(changed ? 1 : 0.6) ?? (changed ? Theme.accentBright : Theme.text2) }
}

extension Desk {
    /// Curves show large when they are bent, when they are the first of their effect, or when somebody opened them.
    func isLarge(_ r: PropRef, _ k: Clip, bent: Bool) -> Bool {
        if let c = curves[r] { return c }
        guard !bent, case .effect(let e) = r.owner, let d = k.effect(e).flatMap({ EffectRegistry.shared[$0.type] }) else { return true }
        return d.params.first { $0.kind == .curve }?.id == r.id
    }
}

private func toneLine(_ points: [Vec2], in a: CGRect) -> Path {
    var line = Path()
    let steps = max(2, Int(a.width / 2))
    for i in 0...steps {
        let x = Double(i) / Double(steps), y = ToneCurve.value(points, x).clamped(0, 1)
        let p = CGPoint(x: a.minX + CGFloat(x) * a.width, y: a.maxY - CGFloat(y) * a.height)
        if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
    }
    return line
}

/// A tone curve as a small picture beside its name. Click it to open or fold the large one.
struct ToneButton: View {
    let points: [Vec2]
    let ink: NSColor
    let open: Bool
    let action: () -> Void
    @State private var over = false
    @Environment(\.controlName) private var name

    var body: some View {
        let edge = over ? Theme.edgeHover : (open ? Theme.edge : Theme.edgeSoft)
        Button(action: action) {
            Canvas { c, s in
                let line = toneLine(points, in: CGRect(origin: .zero, size: s).insetBy(dx: 8, dy: 5))
                c.stroke(line, with: .color((open && !over ? ink.faded(0.6) : ink).ui), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
            }
            .frame(width: Columns.value, height: 21)
            .background(RoundedRectangle(cornerRadius: 5).fill((open ? Theme.raised : Theme.well.faded(over ? 1 : 0.55)).ui))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(edge.ui, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .ownButton().onHover { over = $0 }
        .help(open ? "Fold the curve" : "Open the curve").accessibilityLabel("\(open ? "Fold" : "Open") \(name)")
    }
}

/// A curve over tones: dark to bright from left to right, what becomes of them from bottom to top. Click for a new point, drag it out of the
/// square or ⌥-click it to remove it.
struct ToneField: View {
    let points: [Vec2]
    let ink: NSColor
    var tones: ToneColors?
    let change: ([Vec2], Bool) -> Void
    @State private var held: Int?
    @State private var start: [Vec2] = []
    @State private var over: Int?
    /// This press has done what it had to do.
    @State private var spent = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlName) private var name

    /// Around the square, for the points on its edges.
    private static let rim: CGFloat = 7

    private func area(_ s: CGSize) -> CGRect { CGRect(origin: .zero, size: s).insetBy(dx: ToneField.rim, dy: ToneField.rim) }
    private func spot(_ p: Vec2, _ s: CGSize) -> CGPoint { let a = area(s); return CGPoint(x: a.minX + p.x * a.width, y: a.maxY - p.y * a.height) }
    private func value(_ p: CGPoint, _ s: CGSize) -> Vec2 { let a = area(s); return Vec2(Double((p.x - a.minX) / a.width).clamped(0, 1), Double((a.maxY - p.y) / a.height).clamped(0, 1)) }
    private func near(_ p: CGPoint, _ s: CGSize) -> Int? {
        func away(_ i: Int) -> CGFloat { let q = spot(points[i], s); return hypot(q.x - p.x, q.y - p.y) }
        guard let i = points.indices.min(by: { away($0) < away($1) }), away(i) < 11 else { return nil }
        return i
    }
    private func isEnd(_ i: Int, of list: [Vec2]) -> Bool { i == 0 || i == list.count - 1 }

    var body: some View {
        GeometryReader { g in
            let s = g.size
            Canvas { c, size in draw(&c, size) }
                .contentShape(Rectangle())
                .onContinuousHover { h in
                    if case .active(let p) = h { if held == nil { over = near(p, s) } } else { over = nil }
                }
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in drag(d, s) }.onEnded { _ in
                    if held != nil { change(points, true) }
                    held = nil; spent = false
                })
        }
        .opacity(enabled ? 1 : 0.55)
        .help("Click to add a point. Drag it out of the square, or ⌥-click it, to remove it")
        .accessibilityElement().accessibilityLabel(name).accessibilityValue("A curve with \(points.count) points")
    }

    private func drag(_ d: DragGesture.Value, _ s: CGSize) {
        guard !spent else { return }
        if held == nil {
            start = points
            if let i = near(d.startLocation, s) {
                if Held.keys.contains(.option), !isEnd(i, of: points) {
                    var list = points
                    list.remove(at: i)
                    spent = true; over = nil
                    change(list, true)
                    return
                }
                held = i
            } else {
                let v = value(d.startLocation, s)
                let i = start.firstIndex { $0.x > v.x } ?? start.count
                start.insert(v, at: i)
                held = i
            }
        }
        guard let i = held, start.indices.contains(i) else { return }
        var list = start
        let out = !CGRect(origin: .zero, size: s).insetBy(dx: -20, dy: -20).contains(d.location)
        if out, !isEnd(i, of: start) { list.remove(at: i) } else {
            var v = value(d.location, s)
            let lo = i > 0 ? start[i - 1].x + 0.01 : 0, hi = i < start.count - 1 ? start[i + 1].x - 0.01 : 1
            v.x = min(max(v.x, lo), max(lo, hi))
            if Held.keys.contains(.shift) { v = straight(v, from: start[i]) }
            list[i] = Vec2((v.x * 1000).rounded() / 1000, (v.y * 1000).rounded() / 1000)
        }
        if list != points { change(list, false) }
    }
    /// Shift: only sideways, or only up and down.
    private func straight(_ v: Vec2, from o: Vec2) -> Vec2 { abs(v.x - o.x) > abs(v.y - o.y) ? Vec2(v.x, o.y) : Vec2(o.x, v.y) }

    private func draw(_ c: inout GraphicsContext, _ s: CGSize) {
        let a = area(s)
        if let t = tones {
            // It runs square to the diagonal, which stays clear.
            let colors = Gradient(colors: [t.up.faded(0.24).ui, t.up.faded(0).ui, t.down.faded(0).ui, t.down.faded(0.2).ui])
            let k = a.width * a.height / (a.width * a.width + a.height * a.height), dx = a.height * k, dy = a.width * k
            c.fill(Path(a), with: .linearGradient(colors, startPoint: CGPoint(x: a.midX - dx, y: a.midY - dy), endPoint: CGPoint(x: a.midX + dx, y: a.midY + dy)))
        }
        var grid = Path()
        for i in 0...4 {
            let x = (a.minX + a.width * CGFloat(i) / 4).rounded(.down) + 0.5, y = (a.minY + a.height * CGFloat(i) / 4).rounded(.down) + 0.5
            grid.move(to: CGPoint(x: x, y: a.minY)); grid.addLine(to: CGPoint(x: x, y: a.maxY))
            grid.move(to: CGPoint(x: a.minX, y: y)); grid.addLine(to: CGPoint(x: a.maxX, y: y))
        }
        c.stroke(grid, with: .color(Theme.edgeSoft.ui), lineWidth: 1)
        c.stroke(Path { $0.move(to: CGPoint(x: a.minX, y: a.maxY)); $0.addLine(to: CGPoint(x: a.maxX, y: a.minY)) }, with: .color(Theme.edge.ui), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        let line = toneLine(points, in: a), hot = tones?.up ?? Theme.accentBright, ink = held != nil ? hot : ink
        if tones == nil {
            var under = line
            under.addLine(to: CGPoint(x: a.maxX, y: a.maxY)); under.addLine(to: CGPoint(x: a.minX, y: a.maxY)); under.closeSubpath()
            c.fill(under, with: .color(ink.faded(0.06).ui))
        }
        c.stroke(line, with: .color(ink.ui), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        for i in points.indices {
            let p = spot(points[i], s), r: CGFloat = i == held || i == over ? 4.5 : 3.5
            let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            c.fill(dot, with: .color((i == held ? hot : Theme.well).ui))
            c.stroke(dot, with: .color((i == held || i == over ? hot : ink).ui), lineWidth: 1.4)
        }
        // How bright it was, and what it becomes.
        if let i = held ?? over, points.indices.contains(i) {
            let words = "\((points[i].x * 100).whole) → \((points[i].y * 100).whole) %"
            c.draw(Text(words).font(Theme.digits(10, .medium).ui).foregroundStyle(Theme.text2.ui), at: CGPoint(x: a.minX + 7, y: a.minY + 6), anchor: .topLeading)
        }
    }
}
