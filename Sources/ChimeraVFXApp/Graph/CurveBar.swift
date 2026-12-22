import SwiftUI
import VFXCore

/// The strip over the curve editor: which graph, the numbers of the selected keyframes, and how the scale behaves.
struct CurveBar: View {
    let state: CurveState
    private var model: AppModel { state.model }

    var body: some View {
        HStack(spacing: 0) {
            CurveGraphPicker(state: state).padding(.horizontal, 8).frame(width: TimelineState.header)
            HStack(spacing: 8) {
                GeometryReader { g in
                    Group { if model.keys.isEmpty { CurveFront(state: state) } else { CurveKeyFields(state: state, room: g.size.width) } }
                        .frame(width: g.size.width, height: g.size.height, alignment: .leading).clipped()
                }
                HStack(spacing: 2) {
                    Toggle("Normalize", state.normalized, state.normalized ? "Every property has a range of its own, so small movements show next to large ones. The numbers belong to the one in front" : "One scale for all properties. Switch it on to give each a range of its own") { state.normalized.toggle(); state.fitting = true }
                    Toggle("Fit", state.fitting, state.fitting ? "The scale follows what shows. Scroll up or down to set it by hand" : "Let the scale follow what shows again") { state.fitting.toggle() }
                    IconButton("arrow.left.and.right", "Show all keyframes from left to right", size: 22, glyph: 10.5) { state.frameKeys() }
                }
                .fixedSize()
            }
            .padding(.leading, 10).padding(.trailing, 6)
            if state.showEases {
                Line(vertical: true)
                HStack(spacing: 2) {
                    Label10("Ease")
                    Spacer()
                    EaseActions(state: state)
                    IconButton("sidebar.right", "Hide the eases", on: true, size: 22, glyph: 11) { state.showEases = false }
                }
                .padding(.leading, 10).padding(.trailing, 5).frame(width: CurvePane.eases - 1)
            } else {
                IconButton("sidebar.right", "Show ready-made eases", size: 22, glyph: 11) { state.showEases = true }.padding(.trailing, 5)
            }
        }
        .frame(height: CurvePane.bar)
        .background(Theme.panel.ui)
        .overlay(alignment: .top) { Rectangle().fill(Theme.void.ui).frame(height: 1) }
        .overlay(alignment: .bottom) { Line() }
    }

    /// A word that is lit while something is on.
    private struct Toggle: View {
        let title: String, on: Bool, help: String
        let action: () -> Void
        @State private var over = false
        init(_ title: String, _ on: Bool, _ help: String, action: @escaping () -> Void) { self.title = title; self.on = on; self.help = help; self.action = action }
        var body: some View {
            Button(action: action) {
                Text(title).font(Theme.font(11, on ? 620 : 520).ui).foregroundStyle((on ? Theme.accentBright : (over ? Theme.text : Theme.text2)).ui)
                    .padding(.horizontal, 7).frame(height: 20)
                    .background(RoundedRectangle(cornerRadius: 5).fill((on ? Theme.wash : (over ? Theme.hover.faded(0.7) : .clear)).ui))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { over = $0 }.help(help).accessibilityAddTraits(.isToggle).accessibilityValue(on ? "On" : "Off")
        }
    }
}

/// Value or speed, each with a sentence about what it shows.
private struct CurveGraphPicker: View {
    let state: CurveState
    var body: some View {
        HStack(spacing: 2) {
            half("Value", false, "Value graph: how high the curve is, is what the property is at that moment")
            half("Speed", true, "Speed graph: how high the curve is, is how fast the property is changing at that moment")
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well.ui))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.edgeSoft.ui, lineWidth: 1))
    }
    private func half(_ title: String, _ speed: Bool, _ help: String) -> some View {
        let on = state.speed == speed
        return Button { state.speed = speed } label: {
            Text(title).font(Theme.font(11, on ? 650 : 520).ui).foregroundStyle((on ? Theme.accentBright : Theme.text2).ui)
                .frame(maxWidth: .infinity).frame(height: 17)
                .background(RoundedRectangle(cornerRadius: 4.5).fill((on ? Theme.accentDeep.faded(0.45) : .clear).ui)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// With nothing selected: what is in front, and for a position on a path the one thing worth knowing about it.
private struct CurveFront: View {
    let state: CurveState

    private func about(_ r: PropRef, _ t: CurveTrack, locked: Bool) -> String {
        if locked { return "Locked: its keyframes can be looked at, not changed." }
        if t.nature == .switching { return state.speed ? "It jumps at its keyframes, so it has no speed." : "It jumps at each keyframe. Drag them to change when." }
        if !state.speed, t.nature == .progress { return "Each keyframe is one step up. The curve shows how it gets from one to the next." }
        if !state.speed { return "Drag keyframes and handles. Double-click a curve to add a keyframe." }
        if r.id == "timeRemap" { return "How fast it plays: 1× is normal, 0× a still picture, below that it runs backwards." }
        return "How fast it changes: at 0 it stands still. Drag a handle up for more speed, sideways for a longer ease."
    }

    var body: some View {
        if let r = state.front, let k = state.model.comp.clip(r.clip), let t = state.track(r) {
            HStack(spacing: 8) {
                Text(k.title(r)).font(Theme.font(11.5, 600).ui).foregroundStyle(Theme.text.ui).lineLimit(1)
                let locked = state.model.isLocked(k)
                if t.spec?.isPosition ?? false, t.isAnimated, !locked { CurvePathNote(state: state, prop: r, split: t.prop.split) } else if t.isAnimated {
                    Text(about(r, t, locked: locked)).font(Theme.font(11, 450).ui).foregroundStyle(Theme.text3.ui).lineLimit(1)
                }
            }
        }
    }
}

/// A position moves along a path with one speed for x and y; separated, each has its own.
private struct CurvePathNote: View {
    let state: CurveState
    let prop: PropRef
    let split: Bool
    var short = false
    @State private var glow = false
    var body: some View {
        HStack(spacing: 8) {
            if !short { Text(split ? "X and Y have an ease each." : (state.speed ? "How fast it moves along its path: at 0 it stands still." : "X and Y share one ease along the path. Shape it in the speed graph, or")).font(Theme.font(11, 450).ui).foregroundStyle((glow ? Theme.accentBright : Theme.text3).ui).lineLimit(1) }
            Button { glow = false; state.model.separate(prop, !split) } label: {
                Text(split ? "Join X and Y" : (short || state.speed ? "Separate X and Y" : "separate X and Y")).font(Theme.font(11, 560).ui).foregroundStyle((glow ? Theme.accentInk : Theme.text).ui)
                    .padding(.horizontal, 8).frame(height: 19)
                    .background(RoundedRectangle(cornerRadius: 5).fill((glow ? Theme.accent : Theme.raised).ui))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.edge.ui, lineWidth: glow ? 0 : 1)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).fixedSize()
            .help(split ? "One ease for both, along the path" : "Give X and Y curves of their own, with handles in the value graph")
        }
        .onChange(of: state.hints) { withAnimation(.easeOut(duration: 0.15)) { glow = true }; DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { withAnimation(.easeOut(duration: 0.5)) { glow = false } } }
    }
}

/// What the fields in the strip show: the numbers of the first of the selected keyframes, and what the others don't share.
struct CurveNumbers: Equatable {
    /// One side of a keyframe: its ease, and which part of it is different elsewhere.
    struct Side: Equatable { var ease: Ease; var speeds = false, influences = false }

    let ref: PropRef
    var title = ""
    var time = 0.0, clock = "", frame = 0.0, times = false
    /// None where nothing can be counted, or while keyframes of several properties are selected.
    var values: [Double] = [], mixed: [Bool] = []
    var units: CurveUnits, speeds: CurveUnits
    var integer = false, locked = false
    /// Sides without a move, and moves without handles, have nothing to set.
    var into: Side?, out: Side?
    /// For a position: whether x and y have an ease each.
    var split: Bool?
}

extension CurveState {
    func readNumbers() -> CurveNumbers? {
        let groups = model.keyGroups, c = model.comp, front = front
        guard let first = groups.first(where: { $0.prop == front }) ?? groups.first, let t = track(first.prop), let k = c.clip(first.prop.clip) else { return nil }
        let ref = first.prop, keys = t.prop.keys, list = first.indexes.filter(keys.indices.contains)
        guard let a = list.first else { return nil }
        var f = CurveNumbers(ref: ref, units: CurveUnits(t.spec, speed: false), speeds: CurveUnits(t.spec, t.nature, speed: true))
        f.time = k.start + keys[a].t
        f.clock = c.clock(f.time)
        f.frame = c.frame
        f.times = groups.contains { g in g.indexes.contains { i in abs((c.clip(g.prop.clip)?.start ?? 0) + (track(g.prop)?.prop.keys[i].t ?? 0) - f.time) > 1e-6 } }
        f.locked = model.isLocked(k)
        if groups.count > 1 { f.title = "\(model.keys.count) keyframes"; return f }
        f.title = k.title(ref)
        f.integer = t.spec?.integer ?? false
        if t.spec?.isPosition ?? false { f.split = t.prop.split }
        if t.nature == .numbers {
            f.values = keys[a].v.components ?? []
            f.mixed = f.values.indices.map { d in list.contains { abs((keys[$0].v.components?[d] ?? 0) - f.values[d]) > 1e-9 } }
        }
        guard t.nature != .switching else { return f }
        let all = Set(0..<t.dims), parts = list.map { i in t.path ? [0] : (self.parts[KeyRef(ref, keys[i].t)] ?? all) }
        if let p = parts.first, !t.path, p.count == 1, t.dims > 1, parts.allSatisfy({ $0 == p }) { f.title += " " + CurveColor.names(t.dims)[p.first ?? 0] }
        func side(_ into: Bool) -> CurveNumbers.Side? {
            let own = zip(list, parts).filter { i, _ in let s = into ? i - 1 : i; return s >= 0 && s < keys.count - 1 && keys[s].out != .hold && !t.prop.isFunction(s) }
            let e = own.flatMap { i, p -> [Ease] in let e = t.prop.eases(i, into: into, path: t.path); return p.sorted().map { e[min($0, e.count - 1)] } }
            return e.first.map { x in CurveNumbers.Side(ease: x, speeds: e.contains { abs($0.speed - x.speed) > 1e-6 }, influences: e.contains { abs($0.influence - x.influence) > 1e-6 }) }
        }
        f.into = side(true)
        f.out = side(false)
        return f
    }
}

/// The numbers of the selected keyframes: time, value, and speed and influence on both sides. They change all of them at once.
private struct CurveKeyFields: View {
    let state: CurveState
    /// How wide it may be. Where that isn't enough for everything, what is needed least goes first.
    let room: CGFloat
    @State private var ring = FieldRing()
    private var model: AppModel { state.model }

    var body: some View {
        if let f = state.numbers {
            // The widths of the parts below.
            let sides: CGFloat = (f.into == nil ? 0 : 87) + (f.out == nil ? 0 : 95), name = min(150, (f.title as NSString).size(withAttributes: [.font: Theme.font(11.5, 600)]).width + 2)
            let base = name + 104 + CGFloat(f.values.count) * 80 + 8, places = base + sides + (sides > 0 ? 172 : 0)
            HStack(spacing: 10) {
                Text(f.title).font(Theme.font(11.5, 600).ui).foregroundStyle(Theme.text.ui).lineLimit(1).truncationMode(.middle).frame(width: name, alignment: .leading).help(f.title)
                named("Time") { Field(value: f.time, step: f.frame, width: 62, mixed: f.times, clock: f.clock, place: "time", model: model) { v, done in shift(to: v, done) }.equatable() }
                if !f.values.isEmpty {
                    let names = CurveColor.names(f.values.count), u = f.units
                    HStack(spacing: 4) {
                        ForEach(f.values.indices, id: \.self) { d in
                            Field(value: f.values[d] * u.factor, step: u.factor == 1 ? nil : 0.5, unit: u.unit, integer: f.integer, width: 76, mark: names[d], mixed: f.mixed[d], place: "value \(d)", model: model) { v, done in set(d, v / u.factor, done) }.equatable()
                        }
                    }
                }
                if room >= base + sides { side("In", f.into, f.speeds, true, room >= places); side("Out", f.out, f.speeds, false, room >= places) }
                if let split = f.split, room >= places + 130 { CurvePathNote(state: state, prop: f.ref, split: split, short: true) }
            }
            .disabled(f.locked)
            .environment(\.fieldRing, ring)
            .onAppear { ring.order = order }
        }
    }

    /// The fields that show, for Tab.
    private func order() -> [String] {
        guard let f = state.numbers else { return [] }
        return ["time"] + f.values.indices.map { "value \($0)" } + (f.into == nil ? [] : ["in", "in speed"]) + (f.out == nil ? [] : ["out", "out speed"])
    }

    private func named<V: View>(_ name: String, @ViewBuilder _ v: () -> V) -> some View {
        HStack(spacing: 5) { Text(name).font(Theme.font(10.5, 520).ui).foregroundStyle(Theme.text3.ui).fixedSize(); v() }
    }

    @ViewBuilder private func side(_ name: String, _ s: CurveNumbers.Side?, _ u: CurveUnits, _ into: Bool, _ speeds: Bool) -> some View {
        if let s {
            let v = s.ease.speed * u.factor
            named(name) {
                HStack(spacing: 4) {
                    Field(value: s.ease.influence, range: 0.1...100, step: 0.5, unit: "%", width: 56, mixed: s.influences, place: into ? "in" : "out", model: model) { v, done in ease(into, influence: v, done) }.equatable()
                        .help(into ? "Influence: how far before the keyframe its speed is felt" : "Influence: how far after the keyframe its speed is felt")
                    if speeds {
                        Field(value: v, step: max(0.1, abs(v) / 100), unit: u.unit, digits: CurveUnits.digits(v), width: 82, mixed: s.speeds, place: into ? "in speed" : "out speed", model: model) { v, done in ease(into, speed: v / u.factor, done) }.equatable()
                            .help(into ? "Speed as it reaches the keyframe" : "Speed as it leaves the keyframe")
                    }
                }
            }
        }
    }

    /// A number that is only made again when it is another one, not at every step of a drag. (So what it changes is looked up when it does.)
    private struct Field: View, Equatable {
        let value: Double
        var range: ClosedRange<Double>?, step: Double?
        var unit = "", digits = 1, integer = false
        let width: CGFloat
        var mark = "", mixed = false
        /// A time, as it is shown.
        var clock: String?
        let place: String
        let model: AppModel
        let change: (Double, Bool) -> Void

        static func == (a: Field, b: Field) -> Bool {
            a.value == b.value && a.mixed == b.mixed && a.clock == b.clock && a.unit == b.unit && a.digits == b.digits && a.integer == b.integer && a.range == b.range && a.step == b.step
                && a.width == b.width && a.mark == b.mark && a.place == b.place
        }

        var body: some View {
            NumberField(value, range: range, step: step, unit: unit, digits: digits, integer: integer, width: width, mark: mark, mixed: mixed, words: clock.map(words), place: place, change: change)
                .environment(\.controlName, ["time": "Time", "in": "Influence in", "in speed": "Speed in", "out": "Influence out", "out speed": "Speed out"][place] ?? "Value")
        }

        private func words(_ now: String) -> NumberField.Words {
            .init(show: { t in t == value ? now : model.comp.clock(t) }, read: { s, _ in
                // "1:12:05" is minutes, seconds and frames here, as it is shown.
                let c = model.comp, p = s.split(separator: ":").compactMap { Double($0) }
                if p.count == 3 { return p[0] * 60 + p[1] + p[2] / c.rate.value }
                return TimeText.read(.string(s), rate: c.rate, length: c.duration)
            })
        }
    }

    // MARK: What the fields change

    private func shift(to t: Double, _ done: Bool) {
        let now = state.readNumbers()?.time ?? t
        if model.gesture != "key time" || state.timing == nil { state.timing = (model.keys, now) }
        if let from = state.timing, t != now { model.moveKeys(by: t - from.time, from: from.keys, gesture: "key time") }
        if done { model.endGesture(); state.timing = nil }
    }

    private func set(_ d: Int, _ v: Double, _ done: Bool) {
        guard let ref = state.numbers?.ref, let t = state.track(ref) else { return }
        let both = t.strands.first == [0, 1]
        model.dragKeys("Change Value", "key value") { p, list, path in
            for i in list {
                guard var n = p.keys[i].v.components, n.indices.contains(d) else { continue }
                n[d] = v
                if both { n[1 - d] = v }
                p.setValue(i, t.spec?.coerce(p.keys[i].v.with(components: n)) ?? p.keys[i].v, path: path)
            }
        }
        if done { model.endGesture() }
    }

    private func ease(_ into: Bool, speed: Double? = nil, influence: Double? = nil, _ done: Bool) {
        guard let ref = state.numbers?.ref, let n = state.track(ref)?.dims else { return }
        let parts = state.parts
        model.dragKeys("Change Ease", "key ease") { p, list, path in
            for i in list {
                let s = into ? i - 1 : i
                guard s >= 0, s < p.keys.count - 1, p.keys[s].out != .hold else { continue }
                p.setEase(i, into: into, dims: path ? [0] : (parts[KeyRef(ref, p.keys[i].t)] ?? Set(0..<n)).sorted(), speed: speed, influence: influence, path: path)
            }
        }
        if done { model.endGesture() }
    }
}
