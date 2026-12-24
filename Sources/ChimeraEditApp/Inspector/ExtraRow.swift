import EditAgent
import EditCore
import SwiftUI

/// What clips have besides their settings: how they are fitted, whom they follow, how they mix with what is below, how fast they play.
struct ExtraRow: View {
    let desk: Desk
    let columns: Columns
    let what: PanelLine.Extra

    var body: some View {
        if let k = desk.clip {
            let c = desk.comp, partner = what == .parent ? c.clip(k.parent) : (what == .matte ? c.clip(k.matte?.clip) : nil)
            ExtraBody(desk: desk, columns: columns, what: what, clip: k.bare, others: desk.others.map(\.bare), partner: partner?.bare, comp: c.bare, blurred: what == .bars ? k.blursBars : false).equatable()
        }
    }

    static let fits: [ParamSpec.Option] = [.init("fit", "Fit"), .init("fill", "Fill"), .init("stretch", "Stretch"), .init("none", "1:1")]
    static let between: [ParamSpec.Option] = SlowMotion.allCases.map { .init($0.rawValue, $0.name) }
    /// The slider's place as a speed, in round percents.
    static func speed(_ v: Double) -> Double { let p = pow(2, v) * 100; return (p < 100 ? p.rounded() : (p / 5).rounded() * 5) / 100 }
}

/// The row itself. Like the header, it gets everything without the settings that don't show in it.
struct ExtraBody: View, Equatable {
    let desk: Desk
    let columns: Columns
    let what: PanelLine.Extra
    let clip: Clip
    let others: [Clip]
    /// The clip it follows, or that is its matte.
    let partner: Clip?
    let comp: Comp
    /// Whether it has a blurred copy of itself beside it.
    let blurred: Bool

    nonisolated static func == (a: ExtraBody, b: ExtraBody) -> Bool {
        a.what == b.what && a.clip == b.clip && a.others == b.others && a.partner == b.partner && a.comp == b.comp && a.blurred == b.blurred && a.columns == b.columns
    }

    var body: some View { row(clip, others) }

    private func edit(_ name: String, _ f: @escaping (inout Clip) -> Void) { desk.model.editClips(name, f) }
    private func differ<V: Equatable>(_ k: Clip, _ others: [Clip], _ f: (Clip) -> V) -> Bool { let v = f(k); return others.contains { f($0) != v } }

    @ViewBuilder private func row(_ k: Clip, _ others: [Clip]) -> some View {
        switch what {
        case .fit:
            Row("Fit", columns, help: "How the picture fills the frame at 100 %", changed: k.fit != .fit, reset: { edit("Fit") { $0.fit = .fit } }) {
                ChoiceField(options: ExtraRow.fits, value: differ(k, others, \.fit) ? "" : k.fit.rawValue, room: columns.wide, tryOut: { v in desk.tryOut(v.flatMap { FitMode(rawValue: $0) }.map { f in { $0.fit = f } }) }) { v in if let f = FitMode(rawValue: v) { edit("Fit") { $0.fit = f } } }
            }
        case .bars:
            let set = { (on: Bool) in
                let m = desk.model, ids = m.unlocked(m.clips.filter(m.hasBars)).map(\.id)
                if !ids.isEmpty { m.seat(ids, blurred: on, on ? "Blurred Bars" : comp.bars) }
            }
            Row("Bars", columns, help: "What shows beside the picture: the background, or a soft, larger copy of it", changed: blurred, reset: { set(false) }) {
                ChoiceField(options: [.init("plain", String(comp.bars.prefix(5))), .init("blurred", "Blurred")], value: blurred ? "blurred" : "plain", room: columns.wide, tryOut: { v in let m = desk.model; desk.tryOut(v.map { v in { if m.hasBars($0) { $0.blurBars(v == "blurred", "try") } } }) }) { set($0 == "blurred") }
            }
        case .parent:
            Row("Follows", columns, help: "Another clip (its parent) that this one moves, turns and scales with", changed: k.parent != nil, reset: { desk.model.follow(nil) }) {
                MenuField(differ(k, others, \.parent) ? "–" : (k.parent == nil ? "Nothing" : (partner?.title ?? "Missing")), symbol: partner.map { Theme.symbol($0.kind) }) { parents(k, [k] + others) }
            }
        case .blend:
            Row("Blend Mode", columns, help: "How it mixes with what is below it", changed: k.blend != .normal, reset: { edit("Normal Blend") { $0.blend = .normal } }) {
                MenuField(differ(k, others, \.blend) ? "–" : k.blend.name, left: { desk.tryOut(nil) }) { blends(k.blend) }
            }
        case .matte:
            Row("Matte", columns, help: "Another clip whose picture decides where this one shows. It is not shown itself", changed: k.matte != nil, reset: { edit("Remove Matte") { $0.matte = nil } }) {
                MenuField(differ(k, others, \.matte?.clip) ? "–" : (k.matte == nil ? "None" : (partner?.title ?? "Missing")), symbol: partner.map { Theme.symbol($0.kind) }) { mattes(k, [k] + others) }
            }
        case .matteKind:
            Row("Matte Uses", columns, help: "Alpha: this shows where the other one is solid. Luma: where it is bright") {
                HStack(spacing: 5) {
                    Segments(Binding<Matte.Kind> { k.matte?.kind ?? .alpha } set: { v in edit("Matte") { $0.matte?.kind = v } }, [(.alpha, "Alpha"), (.luma, "Luma")], height: 22)
                    IconButton("circle.lefthalf.filled.inverse", "The other way around: show it where the matte is not", on: k.matte?.inverted ?? false, size: 22, glyph: 11) { let on = !(k.matte?.inverted ?? false); edit("Invert Matte") { $0.matte?.inverted = on } }
                }
            }
        case .speed:
            Row("Speed", columns, help: "200 % plays twice as fast. The clip gets shorter or longer to show the same part", changed: k.speed != 1, reset: { desk.model.setSpeed(1, during: "speed"); desk.model.endGesture() }) {
                let set = { (v: Double, done: Bool) in desk.move("speed", done) { desk.model.setSpeed(v, during: $0) } }
                HStack(spacing: Columns.gap) {
                    // Half as fast and twice as fast are equally far from the middle.
                    SlideBar(log2(max(0.01, k.speed)), in: -3...3, origin: 0, lit: k.speed != 1) { v, done in set(ExtraRow.speed(v), done) }.padding(.horizontal, -1)
                    NumberField(k.speed * 100, range: 1...10000, step: 0.5, unit: "%", width: Columns.value, mixed: differ(k, others, \.speed)) { v, done in set(v / 100, done) }
                }
            }
        case .stretch:
            Row("Stretch To", columns, help: "Plays the same part of the source in another length") {
                NumberField(k.duration, range: comp.frame...86400, step: comp.frame, width: Columns.value, mixed: differ(k, others, \.duration), words: Times.words(comp.rate)) { v, done in desk.move("stretch", done) { desk.model.stretch(to: v, gesture: $0) } }
            }
        case .slowMotion:
            let set = { (w: SlowMotion) in desk.model.setSlowMotion(w) }, moves = desk.model.playsVideo
            Row("Slow Motion", columns, help: "What shows between two frames of \(k.kind == .comp ? "a video in it" : "the video"): the first one for longer, both on top of each other, or a new one in which everything has moved on", changed: k.slowMotion != .repeatFrames, reset: { set(.repeatFrames) }) {
                ChoiceField(options: ExtraRow.between, value: differ(k, others.filter(moves), \.slowMotion) ? "" : k.slowMotion.rawValue, room: columns.wide, tryOut: { v in desk.tryOut(v.flatMap(SlowMotion.init).map { w in { if moves($0) { $0.slowMotion = w } } }) }) { v in if let w = SlowMotion(rawValue: v) { set(w) } }
            }
        case .reverse:
            Row("Reverse", columns, help: "Plays it backwards", changed: k.playsBackwards, reset: { desk.model.reverse(false) }) { Switch(k.playsBackwards) { desk.model.reverse($0) } }
        case .pitch:
            Row("Keep Pitch", columns, help: "Voices stay at their pitch when the speed changes", changed: !k.keepPitch, reset: { edit("Keep Pitch") { $0.keepPitch = true } }) { Switch(k.keepPitch) { on in edit("Keep Pitch") { $0.keepPitch = on } } }
        case .remap:
            let on = !(k.props["timeRemap"]?.keys.isEmpty ?? true)
            Row("Time Remap", columns, help: "Speed ramps and freezes: keyframes say which second of the source shows", changed: on) {
                HStack(spacing: 6) {
                    if on { TextButton("Speed Curve", height: 21) { desk.model.timeline.opened.insert(k.id); desk.showCurves([PropRef(k.id, "timeRemap")]) } }
                    Switch(on) { _ in desk.model.remapTime(k.id) }
                }
            }
        case .shutter:
            let s = comp.shutter
            Row("Shutter", columns, help: "How long the shutter is open, for all clips with motion blur on this timeline. 180° looks like film", changed: s != 180, reset: { desk.model.editComp("Shutter Angle") { $0.shutter = 180 } }) {
                let set = { (v: Double, done: Bool) in desk.move("shutter", done) { g in desk.model.editComp("Shutter Angle", gesture: g) { $0.shutter = v } } }
                HStack(spacing: Columns.gap) {
                    SlideBar(s, in: 0...720, origin: 180, lit: s != 180) { v, done in set(v.rounded(), done) }.padding(.horizontal, -1)
                    NumberField(s, range: 0...720, step: 1, unit: "°", digits: 0, width: Columns.value, change: set)
                }
            }
        }
    }

    private func blends(_ now: EditCore.BlendMode) -> [Menus.Item] {
        // As painters know them: darker, lighter, more contrast, comparing, color, cutting out.
        let first: Set<EditCore.BlendMode> = [.darken, .lighten, .overlay, .difference, .hue, .stencil]
        return EditCore.BlendMode.allCases.flatMap { b -> [Menus.Item] in
            var i = Menus.Item.act(b.name, on: b == now) { edit("\(b.name) Blend") { $0.blend = b } }
            i.over = { desk.tryOut { $0.blend = b } }
            return first.contains(b) ? [.line, i] : [i]
        }
    }

    /// Of several with the same name it also says where they start.
    private func item(_ o: Clip, _ all: [Clip], on: Bool, _ run: @escaping @MainActor () -> Void) -> Menus.Item {
        let clear = all.filter { $0.title == o.title }.count == 1
        return .act(clear ? o.title : "\(o.title) (\(Times.show(o.start, desk.model.comp.rate)))", on: on, image: Menus.symbol(Theme.symbol(o.kind)), run)
    }
    /// Front to back, as the timeline shows them.
    private var stack: [Clip] { desk.model.comp.clips.sorted { ($1.lane, $0.start) < ($0.lane, $1.start) } }

    private func parents(_ k: Clip, _ mine: [Clip]) -> [Menus.Item] {
        let c = desk.model.comp, ids = Set(mine.map(\.id))
        // A clip can't follow one that follows it.
        func loops(_ o: Clip) -> Bool { var x: Clip? = o, n = 0; while let y = x, n < 200 { if ids.contains(y.id) { return true }; x = c.clip(y.parent); n += 1 }; return false }
        let list = stack.filter { $0.kind != .audio && !loops($0) }
        return [.act("Nothing", on: k.parent == nil) { desk.model.follow(nil) }, .act("New Null", image: Menus.symbol(Theme.symbol(.null))) { desk.model.followNull() }]
            + (desk.model.canFollowInVideo ? [.act("Something in the Video…", image: Menus.symbol("scope")) { desk.model.openFollowing() }] : [])
            + (list.isEmpty ? [] : [.line]) + list.map { o in item(o, list, on: o.id == k.parent) { desk.model.follow(o.id) } }
    }

    private func mattes(_ k: Clip, _ mine: [Clip]) -> [Menus.Item] {
        let c = desk.model.comp, ids = Set(mine.map(\.id))
        // One that shows through this clip can't be its matte too: neither could be seen.
        func loops(_ o: Clip) -> Bool { var x: Clip? = o, n = 0; while let y = x, n < 200 { if ids.contains(y.id) { return true }; x = c.clip(y.matte?.clip); n += 1 }; return false }
        let list = stack.filter { $0.kind.isVisual && $0.kind != .adjustment && !loops($0) }
        // The ones that play at the same time are the likely ones.
        let near = list.filter { $0.start < k.end && $0.end > k.start }, far = list.filter { !($0.start < k.end && $0.end > k.start) }
        func use(_ o: Clip) -> Menus.Item { item(o, list, on: o.id == k.matte?.clip) { edit("Matte") { $0.matte = Matte(clip: o.id, kind: $0.matte?.kind ?? .alpha, inverted: $0.matte?.inverted ?? false) } } }
        var out: [Menus.Item] = [.act("None", on: k.matte == nil) { edit("Remove Matte") { $0.matte = nil } }]
        if !near.isEmpty { out += [.line] + near.map(use) }
        if !far.isEmpty { out += [.title("At Other Times")] + far.map(use) }
        return out
    }
}

extension Clip {
    /// Its name, or what it is.
    var title: String { name.isEmpty ? "\(Theme.word(kind)) \(id)" : name }
    /// All but its settings, effects and masks: what lines show that have nothing to do with those. (The one setting that says when what plays stays.)
    var bare: Clip { var k = self; k.props = props["timeRemap"].map { ["timeRemap": $0] } ?? [:]; k.effects = []; k.masks = []; return k }
}

extension Comp {
    /// Without what is in it.
    var bare: Comp { var c = self; c.clips = []; c.markers = []; return c }
}
