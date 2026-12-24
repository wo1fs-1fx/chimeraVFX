import AppKit
import EditCore
import EditRender
import SwiftUI

/// Things below each other in a column of a known width. Unlike a VStack it asks each of them for its height only once.
struct Pile: Layout {
    let width: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: width, height: subviews.reduce(0) { $0 + $1.sizeThatFits(ProposedViewSize(width: width, height: nil)).height })
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = b.minY
        for s in subviews {
            let h = s.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            s.place(at: CGPoint(x: b.minX, y: y), proposal: ProposedViewSize(width: width, height: h))
            y += h
        }
    }
    func explicitAlignment(of g: HorizontalAlignment, in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
    func explicitAlignment(of g: VerticalAlignment, in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
}

/// The places of a row's parts. They are known, so nothing has to be measured to find them: that is what makes many rows scroll smoothly.
struct RowPlaces: Layout {
    enum Part { case mark, label, control }
    struct Is: LayoutValueKey { static let defaultValue = Part.control }
    let columns: Columns
    /// How wide the control is.
    let control: CGFloat
    /// The control can be higher than a row: text of several lines.
    let grows: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let h = grows ? subviews.filter { $0[Is.self] == .control }.map { $0.sizeThatFits(ProposedViewSize(width: control, height: nil)).height }.max() ?? 0 : 0
        return CGSize(width: columns.width, height: max(Columns.row, h))
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let y = b.minY + Columns.row / 2
        for s in subviews {
            switch s[Is.self] {
            case .mark: s.place(at: CGPoint(x: b.minX + Columns.start / 2, y: y), anchor: .center, proposal: ProposedViewSize(width: Columns.start, height: Columns.row))
            case .label: s.place(at: CGPoint(x: b.minX + Columns.start, y: y), anchor: .leading, proposal: ProposedViewSize(width: columns.label, height: Columns.row))
            case .control: s.place(at: CGPoint(x: b.maxX - Columns.edge, y: b.midY), anchor: .trailing, proposal: ProposedViewSize(width: control, height: grows ? nil : Columns.row))
            }
        }
    }
    func explicitAlignment(of g: HorizontalAlignment, in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
    func explicitAlignment(of g: VerticalAlignment, in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
}

/// A line of the panel: something left of the label, the label, and a control on the right.
struct Row<Mark: View, Content: View>: View {
    let columns: Columns
    let label: String
    var help = ""
    /// Something about it was changed: the label is a little brighter.
    var changed = false
    /// How wide the control is when it doesn't fill its column: the label may run on up to it.
    var small: CGFloat?
    /// The control can be higher than a row.
    var grows = false
    var reset: (() -> Void)?
    @ViewBuilder let mark: () -> Mark
    @ViewBuilder let content: () -> Content

    var body: some View {
        let control = small ?? columns.wide
        RowPlaces(columns: columns, control: control, grows: grows) {
            mark().layoutValue(key: RowPlaces.Is.self, value: .mark)
            Text(label).font(Theme.font(11, 480).ui).foregroundStyle((changed ? Theme.text : Theme.text2).ui).lineLimit(1).truncationMode(.tail)
                .frame(width: columns.label + columns.wide - control, height: Columns.row, alignment: .leading).contentShape(Rectangle())
                .help((help.isEmpty ? label : "\(label): \(help)").typeset)
                .onTapGesture(count: 2) { reset?() }
                .layoutValue(key: RowPlaces.Is.self, value: .label)
            content().environment(\.controlName, label)
        }
    }
}

extension Row where Mark == EmptyView {
    init(_ label: String, _ columns: Columns, help: String = "", changed: Bool = false, small: CGFloat? = nil, reset: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.init(columns: columns, label: label, help: help, changed: changed, small: small, reset: reset, mark: { EmptyView() }, content: content)
    }
}

/// The diamond beside a setting: empty when it can move, full on a keyframe, half when its keyframes are elsewhere.
/// Click it to set or remove a keyframe; ⌥-click it to write an expression.
struct KeyMark: View {
    let desk: Desk
    let name: String
    let r: Reading
    /// The pointer is over the row.
    let over: Bool
    @State private var hot = false

    var body: some View {
        if r.mark != .fixed {
            ZStack {
                LightButton { if Held.keys.contains(.option) { desk.toggleExpression(r.ref) } else { desk.model.toggleKey(r.ref) } } label: {
                    let ink = ink, mark = r.mark
                    Canvas { c, size in
                        let box = CGRect(x: size.width / 2 - 4, y: size.height / 2 - 4, width: 8, height: 8)
                        if mark == .here || mark == .elsewhere { c.fill(KeyMark.diamond(box, half: mark == .elsewhere), with: .color(ink.ui)) }
                        c.stroke(KeyMark.diamond(box), with: .color(ink.ui), lineWidth: 1)
                    }
                    .frame(width: 15, height: 20).contentShape(Rectangle())
                }
                .onHover { hot = $0 }
                .help(r.mark == .here ? "Remove the keyframe here" : "Set a keyframe here. ⌥-click for an expression")
                .accessibilityLabel("\(r.mark == .here ? "Remove Keyframe" : "Add Keyframe"): \(name)")
                if over, r.before || r.after {
                    arrow("chevron.compact.left", -1, "Previous keyframe").offset(x: -8).opacity(r.before ? 1 : 0.25).disabled(!r.before)
                    arrow("chevron.compact.right", 1, "Next keyframe").offset(x: 8).opacity(r.after ? 1 : 0.25).disabled(!r.after)
                }
            }
            .offset(x: 1.5)
        }
    }

    private var ink: NSColor {
        switch r.mark {
        case .here, .elsewhere: return hot ? Theme.accentBright : Theme.accent
        default: return hot ? Theme.text : (over ? Theme.text2 : Theme.text3.faded(0.75))
        }
    }
    private func arrow(_ s: String, _ by: Int, _ help: String) -> some View {
        Button { desk.model.jumpKey(r.ref, by) } label: { Image(systemName: s).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.text2.ui).frame(width: 6, height: 20).contentShape(Rectangle()) }
            .ownButton().help(help).accessibilityLabel(help)
    }

    /// The whole diamond or its left half.
    static func diamond(_ r: CGRect, half: Bool = false) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.midX, y: r.minY))
            if !half { p.addLine(to: CGPoint(x: r.maxX, y: r.midY)) }
            p.addLine(to: CGPoint(x: r.midX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.midY)); p.closeSubpath()
        }
    }
}

/// One setting of the clip that shows, or of an effect, mask or transition on it.
struct SettingRow: View {
    let desk: Desk
    let columns: Columns
    let owner: PropRef.Owner
    let id: String
    @State private var last = Last()

    /// What it shows. When it comes to be about another setting, it keeps that until there is room for the new one.
    @MainActor private final class Last {
        private var shown: (spec: ParamSpec, r: Reading)?
        func now(_ d: Desk, _ o: PropRef.Owner, _ id: String) -> (spec: ParamSpec, r: Reading)? {
            guard let s = d.spec(id, o), let r = d.read(o, s) else { return nil }
            if let was = shown, was.r.ref != r.ref, !d.comes() { return was }
            shown = (s, r)
            return shown
        }
    }

    var body: some View { if let n = last.now(desk, owner, id) { SettingBody(desk: desk, columns: columns, spec: n.spec, r: n.r).equatable() } }
}

struct SettingBody: View, Equatable {
    let desk: Desk
    let columns: Columns
    let spec: ParamSpec
    let r: Reading
    @State private var over = false

    nonisolated static func == (a: SettingBody, b: SettingBody) -> Bool { a.r == b.r && a.columns == b.columns && a.spec.name == b.spec.name && a.spec.kind == b.spec.kind }

    var body: some View {
        Pile(width: columns.width) {
            Row(columns: columns, label: spec.label, help: spec.help, changed: r.changed, small: spec.small, grows: spec.kind == .text, reset: { desk.model.reset([r.ref], "Reset \(spec.name)") }) { KeyMark(desk: desk, name: spec.name, r: r, over: over) } content: {
                SettingControl(desk: desk, columns: columns, spec: spec, r: r)
            }
            if r.large {
                ToneField(points: r.value.curve, ink: spec.toneInk(r.changed), tones: spec.tones) { v, done in desk.set(r.ref, .curve(v), done) }
                    .environment(\.controlName, spec.name).frame(width: columns.full, height: 142).well().padding(.leading, Columns.start).padding(.top, 2).padding(.bottom, 6)
            }
            if r.open || r.code != nil { ExpressionLine(desk: desk, columns: columns, spec: spec, r: r) }
        }
        .contentShape(Rectangle())
        .onHover { over = $0 }
        .contextMenu { MenuItems { desk.menu(r, spec) } }
    }
}

/// The control for a setting, by what kind of value it has.
struct SettingControl: View {
    let desk: Desk
    let columns: Columns
    let spec: ParamSpec
    let r: Reading

    private func set(_ v: Value, _ done: Bool = true) { desk.set(r.ref, v, done) }
    private var place: String { "\(r.ref.owner) \(spec.id)" }

    var body: some View {
        switch spec.kind {
        case .number: number
        case .angle:
            HStack(spacing: Columns.gap) {
                Dial(value: r.value.number, up: ["rotation", "rotationX", "rotationY", "animRotation"].contains(spec.id), lit: r.changed) { set(.number(spec.fit($0)), $1) }
                field(r.value.number, "") { set(.number($0), $1) }
            }
        case .point: if spec.isLinked || PointRow.sizes.contains(spec.id) { PointRow(desk: desk, columns: columns, spec: spec, r: r) } else { pair }
        case .color: ColorRow(desk: desk, spec: spec, r: r)
        case .toggle: Switch(r.value.bool) { set(.bool($0)) }.opacity(r.mixed ? 0.5 : 1)
        case .choice: choice
        case .text: WordsRow(desk: desk, spec: spec, r: r)
        case .font: FontField(desk: desk, spec: spec, r: r)
        case .curve: curve
        case .outline: TextButton("Edit on the Picture", symbol: "pencil.and.outline", height: 21) { desk.editOutline(r.ref) }
        case .lut: FileField(desk: desk, spec: spec, r: r)
        case .media: MediaField(desk: desk, spec: spec, r: r)
        case .look: EmptyView()
        }
    }

    @ViewBuilder private var number: some View {
        HStack(spacing: Columns.gap) {
            if spec.isSeed {
                IconButton("dice", "Another one at random", size: 21, glyph: 12) { set(.number(Double(Int.random(in: Int(spec.range?.lowerBound ?? 0)...Int(min(9999, spec.range?.upperBound ?? 9999)))))) }
            } else if let s = spec.slider {
                SlideBar(r.value.number, in: s, origin: spec.def.number, integer: spec.integer, lit: r.changed) { set(.number(spec.round($0)), $1) }.padding(.horizontal, -1)
            }
            field(r.value.number, "") { set(.number($0), $1) }
        }
        .overlay(alignment: .leading) {
            if spec.id == "reveal", r.ref.owner == .clip {
                IconButton("metronome", "Let every word arrive on a beat of its own", size: 18, glyph: 9.5, tint: Theme.text3) { desk.model.wordsOnBeats(r.ref.clip) }.offset(x: -Columns.gap - 15)
            }
        }
    }

    private func field(_ v: Double, _ mark: String, width: CGFloat? = Columns.value, _ change: @escaping (Double, Bool) -> Void) -> some View {
        NumberField(v, range: spec.range, step: spec.step, unit: spec.unit.rawValue, digits: spec.digits, integer: spec.integer, width: width, lit: r.lit, mark: mark, mixed: r.mixed, place: place + mark, change: change)
    }

    private var pair: some View {
        let p = r.value.point
        return HStack(spacing: 6) {
            field(p.x, "X", width: nil) { desk.set(r.ref, .point(Vec2($0, p.y)), part: 0, $1) }
            field(p.y, "Y", width: nil) { desk.set(r.ref, .point(Vec2(p.x, $0)), part: 1, $1) }
        }
    }

    private var curve: some View {
        HStack(spacing: 4) {
            if r.changed {
                IconButton("arrow.uturn.backward", "Straight again", size: 20, glyph: 10) {
                    // It stays open: the next thing to do is to bend it anew.
                    desk.curves[r.ref] = r.large
                    desk.model.reset([r.ref], "Reset \(spec.name)")
                }
            }
            ToneButton(points: r.value.curve, ink: spec.toneInk(r.changed), open: r.large) { withAnimation(Desk.glide) { desk.curves[r.ref] = !r.large } }
                .environment(\.isEnabled, true)
        }
    }

    private var choice: some View {
        ChoiceField(options: spec.options, value: r.mixed ? "" : r.value.text, room: columns.wide, symbols: spec.symbols, lit: r.lit, tryOut: { desk.tryOut(r.ref, $0.map { .text($0) }) }) { set(.text($0)) }
    }
}

/// A choice: words side by side while they fit, else a menu. What the pointer is on in the menu shows in the viewer already.
struct ChoiceField: View {
    let options: [ParamSpec.Option]
    /// Empty when several things are selected and differ.
    let value: String
    let room: CGFloat
    var symbols: [String]?
    var lit = false
    var tryOut: (String?) -> Void = { _ in }
    let choose: (String) -> Void

    var body: some View {
        let pick = Binding<String> { value } set: { if $0 != value { choose($0) } }
        if let symbols { Segments(symbols: pick, zip(options, symbols).map { ($0.id, $1, $0.name) }, height: 22) } else if fits {
            Segments(pick, options.map { ($0.id, $0.name) }, height: 22)
        } else {
            MenuField(value.isEmpty ? "–" : (options.first { $0.id == value }?.name ?? value), lit: lit, left: { tryOut(nil) }) {
                options.map { o in var i = Menus.Item.act(o.name, on: o.id == value) { choose(o.id) }; i.over = { tryOut(o.id) }; return i }
            }
        }
    }

    /// Up to four words that fit side by side.
    private var fits: Bool {
        guard options.count <= 4 else { return false }
        let font = Theme.font(11, 650)
        let words = options.reduce(CGFloat(4)) { $0 + ($1.name as NSString).size(withAttributes: [.font: font]).width + 20 }
        return words <= room
    }
}

extension ParamSpec {
    /// Its name in the panel, where the part's title says already that it is about 3D, and the row above that time is remapped.
    var label: String { id == ClipProps.timeRemap.id ? "Source Time" : (name.hasSuffix(" (3D)") ? String(name.dropLast(5)) : name) }
    /// How wide its control is, when that is less than the column for it.
    var small: CGFloat? {
        switch kind {
        case .toggle: return Switch.width
        case .angle: return 21 + Columns.gap + Columns.value
        case .number: return isSeed ? 21 + Columns.gap + Columns.value : nil
        case .color: return ColorWell.swatch + Columns.gap + Columns.value
        case .curve: return 24 + Columns.value
        default: return nil
        }
    }
    var isSeed: Bool { integer && (id == "seed" || id.hasSuffix("Seed")) }
    /// Digits after the point: enough to see a small step of the slider.
    var digits: Int {
        guard !integer, let s = slider ?? range else { return integer ? 0 : 1 }
        let span = s.upperBound - s.lowerBound
        return span <= 3 ? 3 : (span <= 20 ? 2 : 1)
    }
    /// What a point of dragging in the field changes: a round number that crosses the slider's range in a few hundred points.
    var step: Double {
        guard let s = slider ?? range else { return 1 }
        let span = s.upperBound - s.lowerBound
        if integer { return max(0.05, min(1, span / 200)) }
        return [0.005, 0.01, 0.02, 0.05, 0.1, 0.2, 0.5].first { $0 >= span / 320 } ?? 1
    }
    @MainActor func round(_ v: Double) -> Double { let k = pow(10, Double(Held.keys.contains(.option) ? max(1, digits) : (span100 ? 0 : digits))); return (v * k).rounded() / k }
    /// Sliders over a hundred or more give whole numbers, unless they are moved finely.
    private var span100: Bool { (slider ?? range).map { $0.upperBound - $0.lowerBound >= 100 } ?? false }
    func fit(_ v: Double) -> Double { range.map { v.clamped($0.lowerBound, $0.upperBound) } ?? v }

    /// Choices everybody knows as symbols.
    var symbols: [String]? {
        guard id == "align", options.count == 4 else { return nil }
        return ["text.alignleft", "text.aligncenter", "text.alignright", "text.justify"]
    }
}
