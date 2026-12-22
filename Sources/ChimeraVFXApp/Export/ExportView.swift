import SwiftUI
import VFXCore
import VFXRender

/// The export sheet: what it will look like on the left, what it should become on the right, where it goes below.
struct ExportView: View {
    let model: AppModel
    @State private var form: ExportForm

    init(model: AppModel) {
        self.model = model
        _form = State(initialValue: ExportForm(model.project ?? Project(id: "none", name: "Untitled", width: 16, height: 9, fps: 30), model.comp))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ExportStage(form: form, start: model.player.time).padding(20).frame(width: 486)
                Line(vertical: true)
                VStack(alignment: .leading, spacing: 14) {
                    VStack(spacing: 1) { ForEach(ExportKind.allCases) { k in KindRow(kind: k, on: form.kind == k) { form.kind = k } } }
                    ExportOptions(form: form)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).padding(.vertical, 14).frame(maxWidth: .infinity)
            }
            Line()
            ExportFooter(model: model, form: form).padding(.horizontal, 20).frame(height: 62)
        }
        .frame(width: 880, height: 588).background(Theme.panel.ui)
    }
}

private struct KindRow: View {
    let kind: ExportKind
    let on: Bool
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: kind.symbol).font(.system(size: 13, weight: .medium)).foregroundStyle((on ? Theme.accent : Theme.text2).ui).frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(kind.name).font(Theme.font(12.5, on ? 640 : 560).ui).foregroundStyle(Theme.text.ui)
                    Text(kind.about).font(Theme.font(11, 450).ui).foregroundStyle((on ? Theme.text2 : Theme.text3).ui)
                }
                Spacer(minLength: 4)
                Text(kind.codec).font(Theme.font(10.5, 520).ui).foregroundStyle((on ? Theme.accentBright : Theme.text3).ui)
            }
            .lineLimit(1).padding(.horizontal, 9).frame(height: 37)
            .background(RoundedRectangle(cornerRadius: 8).fill((on ? Theme.wash : (over ? Theme.hover.faded(0.5) : .clear)).ui))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder((on ? Theme.accent.faded(0.5) : .clear).ui, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Size, frame rate, quality and so on: only what matters for the chosen kind.
private struct ExportOptions: View {
    @Bindable var form: ExportForm
    @State private var custom = false

    var body: some View {
        let c = form.choices, picture = form.settings.format.hasPicture
        VStack(alignment: .leading, spacing: 9) {
            if picture {
                row("Size") {
                    PickMenu(form.sizeName(c.size), width: 230) {
                        Button(form.sizeName(.project)) { form.choices.size = .project; custom = false }
                        Divider()
                        ForEach(form.kind.sizes, id: \.self) { n in Button(form.sizeName(.side(n))) { form.choices.size = .side(n); custom = false } }
                        Divider()
                        Button("Custom…") { let s = form.size(c.size) ?? (form.comp.width, form.comp.height); form.choices.size = .custom(s.0, s.1); custom = true }
                    }
                }
                if case .custom(let w, let h) = c.size {
                    row("") {
                        NumberField(Double(w), range: 2...8192, step: 2, integer: true, width: 60) { v, _ in form.choices.size = .custom(Int(v), max(2, Int((v * Double(form.comp.height) / Double(form.comp.width) / 2).rounded()) * 2)) }.help("The height follows")
                        Text("×").font(Theme.font(11, 500).ui).foregroundStyle(Theme.text3.ui)
                        NumberField(Double(h), range: 2...8192, step: 2, integer: true, width: 60) { v, _ in form.choices.size = .custom(w, Int(v)) }.help("Other proportions add bars")
                    }
                }
                row("Frame rate") {
                    PickMenu(c.fps.map { "\(FrameRate($0).name) fps" } ?? "\(form.plan?.rate.name ?? form.comp.rate.name) fps, \(form.kind == .gif ? "as suits a GIF" : "like the project")", width: 230) {
                        Button(form.kind == .gif ? "As suits a GIF" : "Like the project (\(form.comp.rate.name) fps)") { form.choices.fps = nil }
                        Divider()
                        ForEach(form.kind == .gif ? [10, 12, 15, 20, 25] : [23.976, 24, 25, 29.97, 30, 50, 60], id: \.self) { f in Button("\(FrameRate(f).name) fps") { form.choices.fps = f } }
                    }
                }
            }
            if !form.kind.qualities.isEmpty { row("Quality") { Segments($form.choices.quality, form.kind.qualities, height: 22) } }
            if form.kind == .sound { row("Kind") { Segments($form.choices.wav, [(false, "M4A"), (true, "WAV")], height: 22); Text(c.wav ? "Uncompressed" : "Small, plays everywhere").font(Theme.font(11, 450).ui).foregroundStyle(Theme.text3.ui) } }
            HStack(spacing: 22) {
                if form.settings.format.hasSound, picture { toggle("Sound", c.audio) { form.choices.audio = $0 } }
                if form.settings.format.canBeTransparent { toggle("See-through background", c.transparent) { form.choices.transparent = $0 } }
            }
            .padding(.leading, 84)
        }
        .padding(.leading, 9)
    }

    private func row<V: View>(_ title: String, @ViewBuilder _ content: () -> V) -> some View {
        HStack(spacing: 6) { Text(title).font(Theme.font(12, 480).ui).foregroundStyle(Theme.text2.ui).frame(width: 78, alignment: .leading); content(); Spacer(minLength: 0) }.frame(height: 24)
    }

    private func toggle(_ title: String, _ on: Bool, _ change: @escaping (Bool) -> Void) -> some View {
        Button { change(!on) } label: { HStack(spacing: 7) { Switch(on, change: change).allowsHitTesting(false); Text(title).font(Theme.font(12, 480).ui).foregroundStyle(Theme.text.ui) }.contentShape(Rectangle()) }.buttonStyle(.plain)
    }
}

/// The picture, and under it the timeline as a strip: move over it to look around, drag its ends to take only a part.
private struct ExportStage: View {
    let form: ExportForm
    @State private var preview = ExportPreview()
    @State private var time: Double
    @State private var grabbed: Bool?

    init(form: ExportForm, start: Double) { self.form = form; _time = State(initialValue: min(start, max(0, form.comp.duration - form.comp.frame))) }

    var body: some View {
        let c = form.comp
        VStack(alignment: .leading, spacing: 14) {
            ZStack {
                Theme.void.ui
                if form.settings.format.hasPicture {
                    if form.settings.transparent { Checkers().aspectRatio(ratio, contentMode: .fit) }
                    if let i = preview.image { Image(decorative: i, scale: 2).resizable().interpolation(.high).aspectRatio(contentMode: .fit) }
                } else { Image(systemName: "waveform").font(.system(size: 54, weight: .ultraLight)).foregroundStyle(Theme.accent.faded(0.6).ui) }
            }
            .frame(height: 330).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.edgeSoft.ui, lineWidth: 1))
            strip
            HStack(spacing: 8) {
                Segments(Binding(get: { form.range != nil }, set: { on in form.range = on ? marked : nil }), [(false, "Everything"), (true, "A Part")])
                Spacer()
                Text(span).font(Theme.digits(11.5).ui).foregroundStyle(Theme.text2.ui)
            }
            Spacer(minLength: 0)
            notes
        }
        .onAppear { show() }
        .onChange(of: time) { show() }
        .onChange(of: form.settings.transparent) { show() }
        .onChange(of: c.duration) { show() }
    }

    private var ratio: Double { Double(max(1, form.comp.width)) / Double(max(1, form.comp.height)) }
    private func show() { preview.show(form.project, form.comp, at: time, transparent: form.settings.transparent) }

    /// The marked range; without one, the ten seconds around the playhead.
    private var marked: ClosedRange<Double> {
        let c = form.comp, a = c.rangeIn ?? (c.rangeOut == nil ? max(0, min(time, c.duration - 10)) : 0), b = min(c.duration, c.rangeOut ?? (c.rangeIn == nil ? a + 10 : c.duration))
        return a...max(a + c.frame, b)
    }

    private var span: String {
        let c = form.comp, a = form.range?.lowerBound ?? 0, b = form.range?.upperBound ?? c.duration
        return "\(TimeText.clock(a)) – \(TimeText.clock(b))   \(lengthText(b - a)) long"
    }

    @ViewBuilder private var notes: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let t = form.trouble { note(t, Theme.bad, "xmark.octagon.fill") }
            ForEach(form.hints.prefix(3), id: \.self) { h in note(h, Theme.text2, "exclamationmark.triangle.fill") }
        }
    }
    private func note(_ t: String, _ ink: NSColor, _ symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).font(.system(size: 10)).foregroundStyle((ink == Theme.bad ? Theme.bad : Theme.warn).ui)
            Text(t).font(Theme.font(11.5, 460).ui).foregroundStyle(ink.ui).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: The strip

    private var strip: some View {
        GeometryReader { g in
            let d = max(form.comp.frame, form.comp.duration), w = g.size.width, x = { (t: Double) -> CGFloat in CGFloat(t / d) * w }
            let a = x(form.range?.lowerBound ?? 0), b = x(form.range?.upperBound ?? d), px = x(min(time, d))
            ZStack(alignment: .topLeading) {
                Blocks(comp: form.comp).clipShape(RoundedRectangle(cornerRadius: 5))
                Theme.void.faded(0.62).ui.frame(width: max(0, a)).clipShape(RoundedRectangle(cornerRadius: 5))
                Theme.void.faded(0.62).ui.frame(width: max(0, w - b)).clipShape(RoundedRectangle(cornerRadius: 5)).offset(x: b)
                RoundedRectangle(cornerRadius: 5).strokeBorder((form.range == nil ? Theme.edgeHover : Theme.accent).ui, lineWidth: form.range == nil ? 1 : 1.5).frame(width: max(4, b - a)).offset(x: a)
                if form.range != nil { ForEach([a + 4, b - 7], id: \.self) { h in Capsule().fill(Theme.accent.ui).frame(width: 3, height: 14).offset(x: h, y: 13) } }
                Rectangle().fill(Theme.text.ui).frame(width: 1.5, height: 48).offset(x: min(w - 1.5, max(0, px - 0.75)), y: -4)
            }
            .contentShape(Rectangle())
            .onContinuousHover { p in if case .active(let q) = p, grabbed == nil { time = moment(q.x, w, d) } }
            .gesture(DragGesture(minimumDistance: 0).onChanged { e in
                let t = moment(e.location.x, w, d)
                time = t
                if grabbed == nil, let r = form.range, abs(e.translation.width) > 1 {
                    let da = abs(x(r.lowerBound) - e.startLocation.x), db = abs(x(r.upperBound) - e.startLocation.x)
                    if min(da, db) < 12 { grabbed = da <= db }
                }
                if let start = grabbed, let r = form.range {
                    let f = form.comp.frame
                    form.range = start ? min(t, r.upperBound - f)...r.upperBound : r.lowerBound...max(t, r.lowerBound + f)
                }
            }.onEnded { _ in grabbed = nil })
        }
        .frame(height: 40)
    }

    private func moment(_ x: CGFloat, _ w: CGFloat, _ d: Double) -> Double { form.comp.snapToFrame(min(max(0, Double(x / max(1, w)) * d), d)) }
}

/// The clips of a composition, tiny: enough to know where one is.
private struct Blocks: View {
    let comp: Comp
    var body: some View {
        Canvas { g, size in
            g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.well.ui))
            let lanes = comp.clips.map(\.lane), top = lanes.max() ?? 0, count = max(3, top - (lanes.min() ?? 0) + 1), h = size.height / CGFloat(count), d = max(comp.frame, comp.duration)
            for k in comp.clips where k.enabled {
                let r = CGRect(x: CGFloat(k.start / d) * size.width, y: CGFloat(top - k.lane) * h + 0.5, width: max(1, CGFloat(k.duration / d) * size.width - 0.5), height: max(1, h - 1))
                g.fill(Path(roundedRect: r, cornerRadius: min(2, h / 4)), with: .color(Theme.tint(k).bar.ui))
            }
        }
        .drawingGroup()
    }
}

/// What shows through a see-through picture.
struct Checkers: View {
    var size: CGFloat = 8
    var body: some View {
        Canvas { g, s in
            g.fill(Path(CGRect(origin: .zero, size: s)), with: .color(Theme.hex(0x3A3843).ui))
            var p = Path()
            for y in 0...Int(s.height / size) { for x in 0...Int(s.width / size) where (x + y) % 2 == 0 { p.addRect(CGRect(x: CGFloat(x) * size, y: CGFloat(y) * size, width: size, height: size)) } }
            g.fill(p, with: .color(Theme.hex(0x2C2A34).ui))
        }
    }
}

/// Where it goes, how large it gets, and the button.
private struct ExportFooter: View {
    let model: AppModel
    @Bindable var form: ExportForm
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                TextField("", text: $form.name, prompt: Text("Name").foregroundStyle(Theme.text3.ui)).textFieldStyle(.plain).font(Theme.font(12.5, 540).ui).foregroundStyle(Theme.text.ui).tint(Theme.accent.ui).focused($typing)
                    .onSubmit { form.start(model) }
                if !form.ending.isEmpty { Text(form.ending).font(Theme.font(12.5, 460).ui).foregroundStyle(Theme.text3.ui) }
            }
            .padding(.horizontal, 9).frame(width: 232, height: 28).well(typing)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text("in “\(form.folder.lastPathComponent)”").font(Theme.font(12, 480).ui).foregroundStyle(Theme.text2.ui).truncationMode(.middle).help(form.folder.path)
                    LinkButton("Choose…", size: 12) { form.choose(over: NSApp.keyWindow) }
                }
                if let t = form.taken { Text("There is one already: this will be “\(t)”.").font(Theme.font(10.5, 450).ui).foregroundStyle(Theme.text3.ui).truncationMode(.middle).padding(.top, -4) }
            }
            Spacer(minLength: 10)
            if let p = form.plan, form.trouble == nil {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("About \(ByteCountFormatter.string(fromByteCount: Int64(form.bytes), countStyle: .file))").font(Theme.digits(12, .medium).ui).foregroundStyle(Theme.text.ui)
                    Text(verbatim: form.settings.format.hasPicture ? "\(p.width) × \(p.height), \(form.kind == .frames ? "\(p.frames) pictures" : "\(p.rate.name) fps")" : lengthText(p.seconds)).font(Theme.digits(10.5).ui).foregroundStyle(Theme.text3.ui)
                }
                .padding(.trailing, 6)
            }
            TextButton("Cancel", height: 28) { model.panels.showExport = false }.keyboardShortcut(.cancelAction)
            TextButton(model.exports.running == nil ? "Export" : "Add to Queue", style: .accent, height: 28) { form.start(model) }.disabled(!form.canExport).keyboardShortcut(.defaultAction)
        }
        .lineLimit(1)
    }
}
