import AppKit
import EditCore
import EditRender
import SwiftUI
import UniformTypeIdentifiers

// The controls of rows that need more than a slider and a field.

/// A width and a height that can keep their proportions: linked, with one slider for both, or each on its own.
struct PointRow: View {
    /// Settings that are a width and a height.
    static let sizes: Set<String> = ["size", "shapeSize"]
    let desk: Desk
    let columns: Columns
    let spec: ParamSpec
    let r: Reading
    /// Where a drag began: the proportions are kept from there, even through zero.
    @State private var from: Vec2?

    private var linked: Bool { spec.isLinked != desk.unusual.contains(r.ref) }

    var body: some View {
        let p = r.value.point, linked = linked
        HStack(spacing: Columns.gap) {
            if linked, abs(p.x - p.y) < 1e-6, spec.isLinked {
                if let s = spec.slider { SlideBar(p.x, in: s, origin: spec.def.point.x, lit: r.changed) { v, done in let v = spec.round(v); desk.set(r.ref, .point(Vec2(v, v)), done) }.padding(.horizontal, -1) }
                field(p.x, "", Columns.value) { v, done in desk.set(r.ref, .point(Vec2(v, v)), done) }
            } else {
                HStack(spacing: 6) {
                    field(p.x, spec.isLinked ? "X" : "W", nil) { v, done in change(v, p, linked, done, across: true) }
                    field(p.y, spec.isLinked ? "Y" : "H", nil) { v, done in change(v, p, linked, done, across: false) }
                }
            }
        }
        .overlay(alignment: .leading) {
            IconButton(linked ? "link" : "link.badge.plus", linked ? "Width and height change together. Click to change them separately" : "Click to keep the proportions", size: 18, glyph: 9.5, tint: linked ? Theme.text2 : Theme.text3) {
                if desk.unusual.contains(r.ref) { desk.unusual.remove(r.ref) } else { desk.unusual.insert(r.ref) }
            }
            .offset(x: -Columns.gap - 15)
        }
    }

    private func change(_ v: Double, _ now: Vec2, _ linked: Bool, _ done: Bool, across: Bool) {
        let o = from ?? now
        if from == nil, !done { from = now }
        if done { from = nil }
        guard linked else { desk.set(r.ref, .point(across ? Vec2(v, now.y) : Vec2(now.x, v)), part: across ? 0 : 1, done); return }
        let was = across ? o.x : o.y, other = across ? o.y : o.x
        let k = abs(was) > 1e-9 ? v / was : 1
        let second = abs(was) > 1e-9 ? spec.fit((other * k * 10).rounded() / 10) : other
        desk.set(r.ref, .point(across ? Vec2(v, second) : Vec2(second, v)), done)
    }

    private func field(_ v: Double, _ mark: String, _ width: CGFloat?, _ change: @escaping (Double, Bool) -> Void) -> some View {
        NumberField(v, range: spec.range, step: spec.step, unit: spec.unit.rawValue, digits: spec.digits, width: width, lit: r.lit, mark: mark, mixed: r.mixed, place: "\(r.ref.owner) \(spec.id)" + mark, change: change)
    }
}

/// A color: a swatch that opens the color panel, and its hex number.
struct ColorRow: View {
    let desk: Desk
    let spec: ParamSpec
    let r: Reading
    var body: some View {
        ColorWell(color: r.value.color, id: "\(r.ref)", mixed: r.mixed, lit: r.lit, place: "\(r.ref.owner) \(spec.id)", clear: spec.def.color.a < 1 || spec.help.lowercased().contains("clear")) { desk.set(r.ref, .color($0), $1) }
    }
}

/// Text: a big field for what a title says, a small one for the texts of effects.
struct WordsRow: View {
    let desk: Desk
    let spec: ParamSpec
    let r: Reading
    var body: some View {
        WordsField(desk: desk, text: r.mixed ? "" : r.value.text, prompt: r.mixed ? "Different texts" : "", lines: r.ref.owner == .clip && spec.id == "text", place: "\(r.ref.owner) \(spec.id)") { s, done in
            if !r.mixed || !s.isEmpty { desk.set(r.ref, .text(s), done) }
        }
    }
}

struct WordsField: View {
    let desk: Desk
    let text: String
    let prompt: String
    var lines = true
    let place: String
    /// Somebody starts writing.
    var begins: () -> Void = {}
    let change: (String, Bool) -> Void
    @State private var typing = false
    @State private var handle = TextBox.Handle()
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        TextBox(text: text, prompt: prompt, lines: lines, inset: NSSize(width: 7, height: 3.5), handle: handle, tab: { desk.ring.go(from: place, back: $0) }, focus: { typing = $0; if $0 { begins() } }, play: lines ? { desk.model.player.toggle() } : nil, giveUp: { desk.giveUp() }, change: change)
        .well(typing, radius: 5)
        .opacity(enabled ? 1 : 0.55)
        .modifier(RingPlace(place: place) { handle.focus() })
        .padding(.vertical, 1.5)
    }
}

/// A font family, written in its own letters. Opens the list of all of them.
struct FontField: View {
    let desk: Desk
    let spec: ParamSpec
    let r: Reading
    @Environment(\.hostWindow) private var window
    @Environment(\.controlName) private var label
    @State private var over = false

    var body: some View {
        let name = r.mixed ? "–" : r.value.text
        GeometryReader { g in
            Button { FontList.open(name, desk: desk, ref: r.ref, spec: spec, at: g.frame(in: .global), of: window.window) } label: {
                HStack(spacing: 5) {
                    Text(name).font(Fonts.known(name).map { Font($0) } ?? Theme.font(12, 500).ui).foregroundStyle(Theme.text.ui).lineLimit(1)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 7.5, weight: .bold)).foregroundStyle((over ? Theme.text2 : Theme.text3).ui)
                }
                .padding(.horizontal, 7).frame(width: g.size.width, height: 21)
                .background(RoundedRectangle(cornerRadius: 5).fill((over ? Theme.well : Theme.well.faded(0.55)).ui))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder((over ? Theme.edgeHover : Theme.edgeSoft).ui, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .ownButton().accessibilityLabel(label).accessibilityValue(name)
        }
        .frame(height: 21).onHover { over = $0 }
    }
}

/// A color table in a .cube file.
struct FileField: View {
    let desk: Desk
    let spec: ParamSpec
    let r: Reading
    var body: some View {
        let path = r.value.text, name = (path as NSString).lastPathComponent
        HStack(spacing: 4) {
            TextButton(path.isEmpty ? "Choose a File…" : name, symbol: path.isEmpty ? "cube" : nil, height: 21) { choose() }.help(path.isEmpty ? "A color table made elsewhere (.cube)" : path).lineLimit(1).truncationMode(.middle)
            if !path.isEmpty { IconButton("xmark", "Without a color table", size: 20, glyph: 9) { desk.set(r.ref, .text("")) } }
        }
    }

    private func choose() {
        if let u = Finder.choose("Choose a color table (.cube)", "Choose", [UTType(filenameExtension: "cube")].compactMap { $0 }).first { desk.set(r.ref, .text(u.path)) }
    }
}

/// One of the project's pictures or videos.
struct MediaField: View {
    let desk: Desk
    let spec: ParamSpec
    let r: Reading

    var body: some View {
        let item = desk.model.project?.item(r.value.text)
        MenuField(items: items) {
            if let item {
                if let i = desk.picture(item, height: 32) { Image(decorative: i, scale: 2).resizable().aspectRatio(contentMode: .fill).frame(width: 25, height: 15).clipShape(RoundedRectangle(cornerRadius: 2)) }
                Text(item.name).font(Theme.font(11, 520).ui).foregroundStyle(Theme.text.ui).lineLimit(1).truncationMode(.middle)
            } else { Text(r.value.text.isEmpty ? "None" : "Missing").font(Theme.font(11, 520).ui).foregroundStyle((r.value.text.isEmpty ? Theme.text2 : Theme.warn).ui) }
        }
    }

    private func items() -> [Menus.Item] {
        let all = desk.model.project?.media.filter { $0.kind != .audio } ?? [], ref = r.ref, now = r.value.text
        var out: [Menus.Item] = [.act("None", on: now.isEmpty) { desk.set(ref, .text("")) }]
        if !all.isEmpty { out.append(.line) }
        out += all.map { m in
            let i = desk.picture(m, height: 36).map { NSImage(cgImage: $0, size: NSSize(width: 18 * CGFloat($0.width) / CGFloat(max(1, $0.height)), height: 18)) }
            return .act(m.name, on: m.id == now, image: i ?? Menus.symbol(m.kind == .video ? "film" : "photo")) { desk.set(ref, .text(m.id)) }
        }
        return out + [.line, .act("Import…") { desk.model.chooseFiles() }]
    }
}

extension Desk {
    /// A small picture of a file, once there is one. The first time it is asked for, it is made.
    func picture(_ m: MediaItem, height: Int) -> CGImage? {
        _ = pictures
        let p = model.project?.id ?? "", at = m.kind == .video ? min(1, m.duration / 2) : 0
        Filmstrips.shared.request(m, project: p, at: at, height: height) { [weak self] in self?.pictures += 1 }
        return Filmstrips.shared.cached(m, project: p, at: at, height: height)
    }

    func toggleExpression(_ r: PropRef) { if expressions.contains(r) { expressions.remove(r) } else { expressions.insert(r) } }

    /// Drawn outlines are changed in the viewer: it gets the thing that owns this one, and the pen while nothing is drawn yet.
    func editOutline(_ r: PropRef) {
        let isEmpty = model.value(r).outline.points.isEmpty
        switch r.owner {
        case .effect(let e): model.effect = e
        case .mask(let m): model.mask = m
        default: model.viewer.shaping = isEmpty ? nil : r.clip
        }
        model.viewer.handles = true
        model.viewer.tool = isEmpty ? .pen : .select
    }
}
