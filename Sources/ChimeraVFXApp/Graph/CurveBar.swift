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

    private func about(_ r: PropRef, _ t: CurveTrack) -> String {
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
                if t.spec?.isPosition ?? false, t.isAnimated { CurvePathNote(state: state, prop: r, split: t.prop.split) } else if t.isAnimated {
                    Text(about(r, t)).font(Theme.font(11, 450).ui).foregroundStyle(Theme.text3.ui).lineLimit(1)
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

/// The numbers of the selected keyframes: time, value, and speed and influence on both sides. They change all of them at once.
private struct CurveKeyFields: View {
    let state: CurveState
    /// How wide it may be. Where that isn't enough for everything, what is needed least goes first.
    let room: CGFloat
    @State private var ring = FieldRing()
    private var model: AppModel { state.model }

    /// What the fields show: the first of the selected keyframes, and what the others don't share.
    private struct Facts {
        var ref: PropRef, track: CurveTrack
        var time = 0.0, times = false
        var values: [Double] = [], mixed: [Bool] = []
        var into: Ease?, out: Ease?
        var intoMixed = (speed: false, influence: false), outMixed = (speed: false, influence: false)
        var several = false
        /// Which of the dimensions the eases belong to, where they can have different ones.
        var part = ""
    }

    private var facts: Facts? {
        let groups = model.keyGroups
        guard let first = groups.first(where: { $0.prop == state.front }) ?? groups.first, let t = state.track(first.prop), let k = model.comp.clip(first.prop.clip) else { return nil }
        var f = Facts(ref: first.prop, track: t)
        f.several = groups.count > 1
        let list = first.indexes.filter { t.prop.keys.indices.contains($0) }
        guard let a = list.first else { return nil }
        f.time = k.start + t.prop.keys[a].t
        f.times = groups.contains { g in g.indexes.contains { i in abs((model.comp.clip(g.prop.clip)?.start ?? 0) + (state.track(g.prop)?.prop.keys[i].t ?? 0) - f.time) > 1e-6 } }
        f.values = t.prop.keys[a].v.components ?? []
        f.mixed = f.values.indices.map { d in list.contains { abs((t.prop.keys[$0].v.components?[d] ?? 0) - f.values[d]) > 1e-9 } }
        guard t.nature != .switching else { return f }
        let all = Set(0..<t.dims), parts = list.map { i in t.path ? [0] : (state.parts[KeyRef(first.prop, t.prop.keys[i].t)] ?? all) }
        if let p = parts.first, !t.path, p.count == 1, t.dims > 1, parts.allSatisfy({ $0 == p }) { f.part = CurveColor.names(t.dims)[p.first ?? 0] }
        for into in [true, false] {
            // Sides without a move, and moves without handles, have nothing to set.
            let own = zip(list, parts).filter { i, _ in let s = into ? i - 1 : i; return s >= 0 && s < t.prop.keys.count - 1 && t.prop.keys[s].out != .hold && !t.prop.isFunction(s) }
            let e = own.flatMap { i, p -> [Ease] in let e = t.prop.eases(i, into: into, path: t.path); return p.sorted().map { e[min($0, e.count - 1)] } }
            guard let x = e.first else { continue }
            let mixed = (speed: e.contains { abs($0.speed - x.speed) > 1e-6 }, influence: e.contains { abs($0.influence - x.influence) > 1e-6 })
            if into { f.into = x; f.intoMixed = mixed } else { f.out = x; f.outMixed = mixed }
        }
        return f
    }

    var body: some View {
        if let f = facts {
            let title = f.several ? "\(model.keys.count) keyframes" : (model.comp.clip(f.ref.clip)?.title(f.ref) ?? "") + (f.part.isEmpty ? "" : " " + f.part), n = f.several || f.track.nature != .numbers ? 0 : f.values.count
            // The widths of the parts below.
            let sides: CGFloat = f.several ? 0 : (f.into == nil ? 0 : 87) + (f.out == nil ? 0 : 95), name = min(150, (title as NSString).size(withAttributes: [.font: Theme.font(11.5, 600)]).width + 2)
            let base = name + 104 + CGFloat(n) * 80 + 8, places = base + sides + (sides > 0 ? 172 : 0)
            let button = f.track.spec?.isPosition ?? false && !f.several && room >= places + 130, speeds = room >= places, eases = room >= base + sides
            HStack(spacing: 10) {
                Text(title).font(Theme.font(11.5, 600).ui).foregroundStyle(Theme.text.ui).lineLimit(1).truncationMode(.middle).frame(width: name, alignment: .leading).help(title)
                field("Time") {
                    NumberField(f.time, step: model.comp.frame, width: 62, mixed: f.times, words: clock, place: "time") { v, done in shift(by: v - f.time, done) }
                }
                if n > 0 {
                    HStack(spacing: 4) {
                        let names = CurveColor.names(n), u = CurveUnits(f.track.spec, speed: false)
                        ForEach(f.values.indices, id: \.self) { d in
                            NumberField(f.values[d] * u.factor, step: u.factor == 1 ? nil : 0.5, unit: u.unit, digits: 1, integer: f.track.spec?.integer ?? false, width: 76, mark: names[d], mixed: f.mixed[d], place: "value \(d)") { v, done in set(f, d, v / u.factor, done) }
                        }
                    }
                }
                if eases, !f.several { side("In", f, true, speeds); side("Out", f, false, speeds) }
                if button { CurvePathNote(state: state, prop: f.ref, split: f.track.prop.split, short: true) }
            }
            .disabled(state.locked(f.ref))
            .environment(\.fieldRing, ring)
            .onAppear { ring.order = order }
        }
    }

    /// The fields that show, for Tab.
    private func order() -> [String] {
        guard let f = facts else { return [] }
        let values = f.several || f.track.nature != .numbers ? [] : f.values.indices.map { "value \($0)" }
        return ["time"] + values + (f.several ? [] : (f.into == nil ? [] : ["in", "in speed"]) + (f.out == nil ? [] : ["out", "out speed"]))
    }

    private func field<V: View>(_ name: String, @ViewBuilder _ v: () -> V) -> some View {
        HStack(spacing: 5) { Text(name).font(Theme.font(10.5, 520).ui).foregroundStyle(Theme.text3.ui).fixedSize(); v() }
    }

    @ViewBuilder private func side(_ name: String, _ f: Facts, _ into: Bool, _ speeds: Bool) -> some View {
        if let e = into ? f.into : f.out {
            let mixed = into ? f.intoMixed : f.outMixed, u = CurveUnits(f.track.spec, f.track.nature, speed: true), v = e.speed * u.factor
            field(name) {
                HStack(spacing: 4) {
                    NumberField(e.influence, range: 0.1...100, step: 0.5, unit: "%", digits: 1, width: 56, mixed: mixed.influence, place: into ? "in" : "out") { v, done in ease(f, into, influence: v, done) }
                        .help(into ? "Influence: how far before the keyframe its speed is felt" : "Influence: how far after the keyframe its speed is felt")
                    if speeds {
                        NumberField(v, step: max(0.1, abs(v) / 100), unit: u.unit, digits: CurveUnits.digits(v), width: 82, mixed: mixed.speed, place: into ? "in speed" : "out speed") { v, done in ease(f, into, speed: v / u.factor, done) }
                            .help(into ? "Speed as it reaches the keyframe" : "Speed as it leaves the keyframe")
                    }
                }
            }
        }
    }

    private var clock: NumberField.Words {
        let c = model.comp, r = c.rate, len = c.duration
        return .init(show: { c.clock($0) }, read: { s, _ in
            // "1:12:05" is minutes, seconds and frames here, as it is shown.
            let p = s.split(separator: ":").compactMap { Double($0) }
            if p.count == 3 { return p[0] * 60 + p[1] + p[2] / r.value }
            return TimeText.read(.string(s), rate: r, length: len)
        })
    }

    private func shift(by dt: Double, _ done: Bool) {
        if model.gesture != "key time" || state.timing == nil { state.timing = (model.keys, facts?.time ?? 0) }
        if let from = state.timing, dt != 0 { model.moveKeys(by: (facts?.time ?? 0) + dt - from.time, from: from.keys, gesture: "key time") }
        if done { model.endGesture(); state.timing = nil }
    }

    private func set(_ f: Facts, _ d: Int, _ v: Double, _ done: Bool) {
        let both = f.track.strands.first == [0, 1]
        model.dragKeys("Change Value", "key value") { p, list, path in
            for i in list {
                guard var n = p.keys[i].v.components, n.indices.contains(d) else { continue }
                n[d] = v
                if both { n[1 - d] = v }
                p.setValue(i, f.track.spec?.coerce(p.keys[i].v.with(components: n)) ?? p.keys[i].v, path: path)
            }
        }
        if done { model.endGesture() }
    }

    private func ease(_ f: Facts, _ into: Bool, speed: Double? = nil, influence: Double? = nil, _ done: Bool) {
        let ref = f.ref, parts = state.parts, n = f.track.dims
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
