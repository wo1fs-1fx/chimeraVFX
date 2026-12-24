import AppKit
import EditCore
import SwiftUI

/// The selected keyframes: what kind they are, how the value arrives and leaves, when they are and what they hold.
struct KeysPart: View {
    let desk: Desk
    let columns: Columns
    @State private var over = false
    /// The keyframes as they were when a drag of their time began.
    @State private var start: Set<KeyRef>?

    var body: some View {
        let k = KeySummary(desk.model), open = desk.folds["keys"] ?? true
        VStack(alignment: .leading, spacing: 0) {
            title(k, open)
            if open, let first = k.first {
                Group {
                    Segments(Binding<Keyframe.Side?> { k.side } set: { if let s = $0 { set(s) } }, [(.linear, "Linear"), (.bezier, "Eased"), (.auto, "Auto"), (.hold, "Hold")], height: 24, fills: true)
                        .padding(.horizontal, Columns.edge).padding(.bottom, 5)
                    eases(k)
                    Row("Time", columns, help: "When it is: minutes, seconds, frames. “+10f” moves it by ten frames") {
                        NumberField(k.time, range: 0...86400, step: desk.model.comp.frame, width: Columns.value, mixed: k.mixedTime, words: Times.words(desk.model.comp.rate), place: "key time") { v, done in move(v - k.time, k, done) }
                    }
                    if k.starts.count > 1 { Row("Stagger", columns, help: "The keyframes of each clip, or of each setting of one clip, come later than the ones before") { StaggerField(desk: desk, starts: k.starts, comp: desk.model.comp) } }
                    if let s = k.spec { KeyValue(desk: desk, columns: columns, spec: s, value: first.v, mixed: k.mixedValue) }
                    curves(k)
                    HStack(spacing: 6) {
                        WideButton(title: desk.model.panels.showCurves ? "Show Only These Curves" : "Open Curve Editor", symbol: "point.topleft.down.to.point.bottomright.curvepath") { desk.showCurves(Set(k.props)) }.help("Shape the curves by hand (G)")
                        IconButton("arrow.left.arrow.right", k.count > k.props.count ? "Turn the selected keyframes around" : "Play the whole animation backwards", size: 26, glyph: 11) { desk.model.reverseKeys() }
                        IconButton("trash", "Delete the selected keyframes (⌫)", size: 26, glyph: 11) { desk.model.deleteKeys() }
                    }
                    .padding(.horizontal, Columns.edge).padding(.top, 8).padding(.bottom, 10)
                }
                .disabled(k.locked)
            }
        }
        .frame(width: columns.width, alignment: .leading)
        .background(Theme.accent.faded(0.045).ui)
    }

    private func title(_ k: KeySummary, _ open: Bool) -> some View {
        HStack(spacing: 0) {
            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle((over ? Theme.text2 : Theme.text3).ui).rotationEffect(.degrees(open ? 90 : 0)).offset(x: 1.5).frame(width: Columns.start)
            Label10(k.count == 1 ? "Keyframe" : "\(k.count) Keyframes", color: Theme.accentBright)
            Spacer(minLength: 8)
            Text(k.names).font(Theme.font(11, 500).ui).foregroundStyle(Theme.text2.ui).lineLimit(1).truncationMode(.middle).help(k.list)
        }
        .padding(.trailing, Columns.edge).frame(width: columns.width, height: 30).contentShape(Rectangle())
        .onHover { over = $0 }.onTapGesture { desk.fold("keys", !open) }
    }

    private func set(_ s: Keyframe.Side) { if s == .bezier { desk.model.easyEase() } else { desk.model.setSides(s) } }

    // MARK: Eases

    @ViewBuilder private func eases(_ k: KeySummary) -> some View {
        let half = ((columns.wide - 6) / 2).rounded(.down)
        HStack(spacing: 6) {
            Spacer(minLength: 0)
            Text("Influence").frame(width: half, alignment: .trailing)
            Text("Speed").frame(width: half, alignment: .trailing)
        }
        .font(Theme.font(10, 480).ui).foregroundStyle(Theme.text3.ui).padding(.trailing, Columns.edge + 6).frame(width: columns.width, height: 13)
        ease(k, into: true, half)
        ease(k, into: false, half)
    }

    private func ease(_ k: KeySummary, into: Bool, _ half: CGFloat) -> some View {
        let e = into ? k.into : k.out, mixed = into ? k.mixedInto : k.mixedOut, u = CurveUnits(k.spec, speed: true), speed = (e?.speed ?? 0) * u.factor
        return Row(columns: columns, label: into ? "Arrives" : "Leaves", help: into ? "How the value comes to the keyframe: with which speed, and how much of the way there that speed shapes (also known as incoming velocity and influence)"
            : "How the value leaves the keyframe: with which speed, and how much of the way that speed shapes (also known as outgoing velocity and influence)", mark: {
                IconButton(into ? "arrow.down.right" : "arrow.up.right", into ? "Ease in: come to rest at the keyframe (⇧F9)" : "Ease out: start slowly from the keyframe (⇧⌘F9)", size: 19, glyph: 9, tint: Theme.text3) { desk.model.easyEase(into: into, out: !into) }
            }) {
            HStack(spacing: 6) {
                NumberField(e?.influence ?? 0, range: 0.1...100, step: 0.25, unit: "%", width: half, mixed: mixed, place: into ? "key in" : "key out") { v, done in change(into, nil, v, done) }
                NumberField(speed, step: k.speedStep, unit: u.unit, digits: CurveUnits.digits(speed), width: half, mixed: mixed, place: into ? "key in speed" : "key out speed") { v, done in change(into, v / u.factor, nil, done) }
            }
        }
        .disabled(e == nil).opacity(e == nil ? 0.5 : 1)
    }

    private func change(_ into: Bool, _ speed: Double?, _ influence: Double?, _ done: Bool) {
        desk.move("ease", done) { g in desk.model.editKeys("Change Ease", gesture: g) { p, list, path in for i in list { p.setEase(i, into: into, speed: speed, influence: influence, path: path) } } }
    }

    // MARK: Time

    private func move(_ by: Double, _ k: KeySummary, _ done: Bool) {
        let from = start ?? desk.model.keys
        if start == nil { start = from }
        // Measured from where the drag began, not from the last small step.
        let was = from.map { ($0.t, desk.model.comp.clip($0.prop.clip)?.start ?? 0) }.map { $0.0 + $0.1 }.min() ?? k.time
        desk.move("key time", done) { desk.model.moveKeys(by: k.time + by - was, from: from, gesture: $0) }
        if done { start = nil }
    }

    // MARK: Curves

    private func curves(_ k: KeySummary) -> some View {
        let list = Easing.all.filter { !["linear", "hold", "easyEase", "easeIn", "easeOut"].contains($0.id) }
        return VStack(spacing: 5) {
            ForEach(0..<((list.count + 6) / 7), id: \.self) { y in
                HStack(spacing: 5) { ForEach(list[(y * 7)..<min(list.count, y * 7 + 7)]) { c in CurveTile(curve: c, on: k.curve == c.id) { desk.model.setCurve(c) } } }
            }
        }
        .padding(.horizontal, Columns.edge).padding(.top, 7)
    }
}

/// A curve as a small picture.
struct CurveTile: View {
    let curve: EaseCurve
    var on = false
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            Canvas { c, s in
                // Curves that go past their ends are drawn smaller, so that all of them fits.
                let ys = (0...60).map { curve(Double($0) / 60) }, lo = min(-0.12, ys.min() ?? 0), hi = max(1.12, ys.max() ?? 1)
                let box = CGRect(x: 6, y: 4.5, width: s.width - 12, height: s.height - 9)
                var p = Path()
                for (i, y) in ys.enumerated() {
                    let q = CGPoint(x: box.minX + CGFloat(i) / 60 * box.width, y: box.maxY - CGFloat((y - lo) / (hi - lo)) * box.height)
                    if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
                c.stroke(p, with: .color((on || over ? Theme.accentBright : Theme.text2).ui), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
            }
            .frame(maxWidth: .infinity).frame(height: 25)
            .background(RoundedRectangle(cornerRadius: 5).fill((on ? Theme.accentDeep.faded(0.4) : (over ? Theme.hover : Theme.well)).ui))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder((on ? Theme.accent.faded(0.6) : (over ? Theme.edgeHover : Theme.edgeSoft)).ui))
            .contentShape(Rectangle())
        }
        .ownButton().onHover { over = $0 }.help("\(curve.name): \(curve.about)").accessibilityLabel(curve.name)
    }
}

/// What the selected keyframes hold: all of them get what is set here.
private struct KeyValue: View {
    let desk: Desk
    let columns: Columns
    let spec: ParamSpec
    let value: Value
    let mixed: Bool

    private func set(_ done: Bool = true, _ f: @escaping (Value) -> Value) {
        desk.move("key value", done) { g in desk.model.editKeys("Change \(spec.name)", gesture: g) { p, list, path in for i in list { p.setValue(i, spec.coerce(f(p.keys[i].v)) ?? f(p.keys[i].v), path: path) } } }
    }

    var body: some View {
        if [.number, .angle, .point, .color, .toggle, .choice].contains(spec.kind) {
            Row(spec.name, columns, help: "What the keyframe holds") {
                switch spec.kind {
                case .point:
                    let p = value.point
                    HStack(spacing: 6) {
                        field(p.x, "X", nil) { v, done in set(done) { .point(Vec2(one(v, $0.point.x), $0.point.y)) } }
                        field(p.y, "Y", nil) { v, done in set(done) { .point(Vec2($0.point.x, one(v, $0.point.y))) } }
                    }
                case .color: ColorWell(color: value.color, id: "key", mixed: mixed, lit: true) { c, done in set(done) { _ in .color(c) } }
                case .toggle: Switch(value.bool) { on in set { _ in .bool(on) } }
                case .choice: ChoiceField(options: spec.options, value: mixed ? "" : value.text, room: columns.wide, symbols: spec.symbols, lit: true) { v in set { _ in .text(v) } }
                default: field(value.number, "", Columns.value) { v, done in set(done) { .number(one(v, $0.number)) } }
                }
            }
        }
    }

    /// Dragged, each keyframe goes on from its own number; typed, all of them get the same.
    private func one(_ v: Double, _ own: Double) -> Double { Held.change?(own) ?? v }

    private func field(_ v: Double, _ mark: String, _ width: CGFloat?, _ change: @escaping (Double, Bool) -> Void) -> some View {
        NumberField(v, range: spec.range, step: spec.step, unit: spec.unit.rawValue, digits: spec.digits, integer: spec.integer, width: width, lit: true, mark: mark, mixed: mixed, place: "key value\(mark)", change: change)
    }
}

/// What the selected keyframes have in common.
@MainActor
struct KeySummary {
    var count = 0
    var props: [PropRef] = []
    var names = "", list = ""
    /// The setting, when all of them are of one kind.
    var spec: ParamSpec?
    var first: Keyframe?
    /// nil when they differ.
    var side: Keyframe.Side?
    var into: Ease?, out: Ease?
    var mixedInto = false, mixedOut = false, mixedValue = false, mixedTime = false
    /// When the first of them is, in the composition.
    var time = 0.0
    /// The same for the keyframes of each clip, or of each setting of a single one.
    var starts: [Double] = []
    /// The ready-made curve the moves between them have.
    var curve: String?
    var speedStep = 1.0
    var locked = false
    /// The fields that show them, in order, for the Tab key.
    var places: [String] {
        guard count > 0, !locked else { return [] }
        let values = switch spec?.kind { case .point: ["key valueX", "key valueY"]; case .number, .angle: ["key value"]; default: [String]() }
        return (into == nil ? [] : ["key in", "key in speed"]) + (out == nil ? [] : ["key out", "key out speed"]) + ["key time"] + values
    }

    init(_ m: AppModel) {
        let comp = m.comp, order = Dictionary(comp.clips.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        let groups = m.keyGroups.sorted { a, b in (order[a.prop.clip] ?? 0, a.prop.id) < (order[b.prop.clip] ?? 0, b.prop.id) }
        props = groups.map(\.prop)
        count = groups.reduce(0) { $0 + $1.indexes.count }
        var titles: [String] = [], sides: Set<Keyframe.Side> = [], mixedSides = false, begun = false, curves: Set<String> = [], made = false
        time = .infinity
        var last = -Double.infinity
        for g in groups {
            guard let k = comp.clip(g.prop.clip) else { continue }
            let p = k.prop(g.prop), s = k.spec(g.prop), path = p.followsPath(s), title = k.title(g.prop)
            if !titles.contains(title) { titles.append(title) }
            locked = locked || k.locked || comp.lane(k.lane).locked
            if !begun { spec = s } else if spec?.id != s?.id || spec?.kind != s?.kind { spec = nil }
            // The moves that a ready-made curve would change: between selected keyframes, or to a single one.
            let ends = g.indexes.dropFirst(), between = zip(g.indexes, ends).filter { $0 + 1 == $1 }.map(\.0)
            for i in between.isEmpty ? g.indexes.map({ max(0, $0 - 1) }) : between where i + 1 < p.keys.count {
                // Two different ones say it already.
                if curves.count > 1 { break }
                curves.insert(p.keys[i].curve ?? p.curveName(i, path: path) ?? "")
            }
            for i in g.indexes {
                let key = p.keys[i]
                made = made || key.curve != nil
                time = min(time, k.start + key.t); last = max(last, k.start + key.t)
                // The first keyframe has nothing before it, the last nothing after it: that side doesn't count.
                let a = i > 0 ? key.into : key.out, b = i < p.keys.count - 1 ? key.out : key.into
                if key.out == .hold { sides.insert(.hold) } else if a == b || p.keys.count == 1 { sides.insert(b) } else { mixedSides = true }
                guard begun else { first = key; into = p.ease(i, into: true, path: path); out = p.ease(i, into: false, path: path); begun = true; continue }
                if mixedInto, mixedOut, mixedValue { continue }
                if key.v != first?.v { mixedValue = true }
                if let e = p.ease(i, into: true, path: path) { if let o = into { mixedInto = mixedInto || !e.isClose(o) } else { into = e } }
                if let e = p.ease(i, into: false, path: path) { if let o = out { mixedOut = mixedOut || !e.isClose(o) } else { out = e } }
            }
        }
        mixedTime = last - time > comp.frame / 2
        if !time.isFinite { time = 0 }
        // (Of thousands nobody wants to know.)
        if groups.count > 1, count < 2000 { starts = AppModel.turns(m.keys, in: comp).map(\.at) }
        side = mixedSides || sides.count != 1 || made ? nil : sides.first
        curve = curves.count == 1 ? curves.first : nil
        names = titles.count == 1 ? titles[0] : (titles.isEmpty ? "" : "\(titles.count) settings")
        list = titles.prefix(20).joined(separator: "\n")
        speedStep = max(0.1, (spec?.step ?? 1) * 2)
    }
}

extension Ease {
    func isClose(_ o: Ease) -> Bool { abs(speed - o.speed) < 0.01 * max(1, abs(speed)) && abs(influence - o.influence) < 0.05 }
}

extension Prop {
    /// How the value moves at one side of a keyframe, whatever kind of side it is. nil where there is no neighbour, and where there is nothing to
    /// shape: while it holds, or bounces.
    func ease(_ i: Int, into: Bool, _ d: Int = 0, path: Bool) -> Ease? {
        let s = into ? i - 1 : i
        guard s >= 0, s + 1 < keys.count, keys[s].out != .hold, !isFunction(s) else { return nil }
        let c = curve(s, d, path: path), dt = c.t1 - c.t0
        guard dt > 1e-9 else { return nil }
        let t = into ? c.t1 - c.h1.t : c.h0.t - c.t0, v = into ? c.v1 - c.h1.v : c.h0.v - c.v0
        return Ease(speed: t > 1e-9 ? v / t : 0, influence: t / dt * 100)
    }

    /// Changes the speed or the influence at one side of a keyframe. Where the value has several numbers, they keep their proportions.
    mutating func setEase(_ i: Int, into: Bool, speed: Double?, influence: Double?, path: Bool) {
        guard ease(i, into: into, path: path) != nil else { return }
        let n = path ? 1 : (keys[i].v.components?.count ?? 1)
        let old = (0..<n).map { ease(i, into: into, $0, path: path) ?? .easy }, first = old[0].speed
        let new = old.enumerated().map { d, e -> Ease in
            var s = e.speed
            if let speed { s = d > 0 && abs(first) > 1e-9 ? e.speed * speed / first : speed }
            return Ease(speed: s, influence: influence ?? e.influence)
        }
        if into {
            keys[i].into = .bezier; keys[i].intoEase = new
            keys[i - 1].curve = nil
        } else {
            keys[i].out = .bezier; keys[i].outEase = new
            keys[i].curve = nil
        }
    }

    /// The ready-made curve a move has, found by its shape.
    func curveName(_ i: Int, path: Bool) -> String? {
        let c = curve(i, 0, path: path), dt = c.t1 - c.t0, dv = c.v1 - c.v0
        guard !c.hold, dt > 1e-9, abs(dv) > 1e-9 else { return nil }
        let x1 = (c.h0.t - c.t0) / dt, y1 = (c.h0.v - c.v0) / dv, x2 = (c.h1.t - c.t0) / dt, y2 = (c.h1.v - c.v0) / dv
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.012 }
        return Prop.shapes.first { near(x1, $0.x1) && near(y1, $0.y1) && near(x2, $0.x2) && near(y2, $0.y2) }?.id
    }
    /// The handles of the ready-made curves: a plain table, for asking about thousands of keyframes.
    private static let shapes: [(id: String, x1: Double, y1: Double, x2: Double, y2: Double)] = Easing.all.compactMap { e in
        guard case .bezier(let b) = e.shape else { return nil }
        return (e.id, b.x1, b.y1, b.x2, b.y2)
    }
}
