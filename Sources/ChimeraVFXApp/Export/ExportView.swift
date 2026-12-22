import SwiftUI
import VFXCore
import VFXRender

/// The export sheet: what it will look like on the left, what it should become on the right, where it goes below.
struct ExportView: View {
    let model: AppModel
    @State private var form: ExportForm
    @State private var window = WindowBox()

    init(model: AppModel) {
        self.model = model
        _form = State(initialValue: ExportForm(model.project ?? Project(id: "none", name: "Untitled", width: 16, height: 9, fps: 30), model.comp, model.exports))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ExportStage(model: model, form: form).padding(20).frame(width: 560)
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
        .frame(width: 954, height: 552).background(Theme.panel.ui).background(WindowReader(box: window)).environment(\.hostWindow, window)
        .onExitCommand { model.panels.showExport = false }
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
                    Text(kind.about).font(Theme.font(11, 450).ui).foregroundStyle(Theme.text2.ui)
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

    var body: some View {
        let c = form.choices, picture = form.settings.format.hasPicture
        VStack(alignment: .leading, spacing: 9) {
            if picture {
                row("Size") {
                    menu(form.sizeName(c.size)) {
                        [size(.project), .line] + form.kind.sizes.map { size(.side($0)) } + [.line, .act("Custom…", on: isCustom) { let s = form.size(c.size) ?? (form.comp.width, form.comp.height); form.choices.size = .custom(s.0, s.1) }]
                    }
                }
                if case .custom(let w, let h) = c.size {
                    row("") {
                        NumberField(Double(w), range: 2...8192, step: 2, integer: true, width: 60) { v, _ in form.choices.size = .custom(Int(v), max(2, Int((v * Double(form.comp.height) / Double(form.comp.width) / 2).rounded()) * 2)) }.help("The height follows").environment(\.controlName, "Width")
                        Text("×").font(Theme.font(11, 500).ui).foregroundStyle(Theme.text3.ui)
                        NumberField(Double(h), range: 2...8192, step: 2, integer: true, width: 60) { v, _ in form.choices.size = .custom(w, Int(v)) }.help("Other proportions add bars").environment(\.controlName, "Height")
                    }
                }
                row("Frame rate") {
                    menu(c.fps.map { "\(FrameRate($0).name) fps" } ?? "\(form.plan?.rate.name ?? form.comp.rate.name) fps, \(form.kind == .gif ? "as suits a GIF" : "like the project")") {
                        let own = Menus.Item.act(form.kind == .gif ? "As suits a GIF" : "Like the project (\(form.comp.rate.name) fps)", on: c.fps == nil) { form.choices.fps = nil }
                        return [own, .line] + (form.kind == .gif ? [10, 12, 15, 20, 25] : [23.976, 24, 25, 29.97, 30, 50, 60]).map { f in .act("\(FrameRate(f).name) fps", on: c.fps == f) { form.choices.fps = f } }
                    }
                }
            }
            if !form.kind.qualities.isEmpty { row("Quality") { Segments($form.choices.quality, form.kind.qualities, height: 22) } }
            if form.kind == .sound { row("Kind") { Segments($form.choices.wav, [(false, "M4A"), (true, "WAV")], height: 22); Text(c.wav ? "Uncompressed" : "Small, plays everywhere").font(Theme.font(11, 450).ui).foregroundStyle(Theme.text3.ui) } }
            HStack(spacing: 22) {
                if form.settings.format.hasSound, picture {
                    if form.audible { toggle("Sound", c.audio) { form.choices.audio = $0 } } else { Text("No sound on the timeline").font(Theme.font(12, 460).ui).foregroundStyle(Theme.text3.ui).frame(height: 18) }
                }
                if form.settings.format.canBeTransparent { toggle("See-through background", c.transparent) { form.choices.transparent = $0 } }
            }
            .padding(.leading, 84)
        }
        .padding(.leading, 9)
    }

    private var isCustom: Bool { if case .custom = form.choices.size { return true }; return false }
    private func size(_ s: ExportChoices.Size) -> Menus.Item { .act(form.sizeName(s), on: form.choices.size == s) { form.choices.size = s } }
    private func menu(_ title: String, _ items: @escaping () -> [Menus.Item]) -> some View { MenuField(width: 230, items: items) { Text(title).font(Theme.font(11, 520).ui).foregroundStyle(Theme.text.ui).lineLimit(1) } }

    private func row<V: View>(_ title: String, @ViewBuilder _ content: () -> V) -> some View {
        HStack(spacing: 6) { Text(title).font(Theme.font(12, 480).ui).foregroundStyle(Theme.text2.ui).frame(width: 78, alignment: .leading); content().environment(\.controlName, title); Spacer(minLength: 0) }.frame(height: 24)
    }

    private func toggle(_ title: String, _ on: Bool, _ change: @escaping (Bool) -> Void) -> some View {
        Button { change(!on) } label: { HStack(spacing: 7) { Switch(on, change: change).allowsHitTesting(false); Text(title).font(Theme.font(12, 480).ui).foregroundStyle(Theme.text.ui) }.contentShape(Rectangle()) }.buttonStyle(.plain)
    }
}

/// The picture, and under it the timeline as a strip: move over it to look around, drag its ends to take only a part.
private struct ExportStage: View {
    let model: AppModel
    let form: ExportForm
    @State private var preview = ExportPreview()
    @State private var time: Double
    @State private var grabbed: Bool?

    init(model: AppModel, form: ExportForm) { self.model = model; self.form = form; _time = State(initialValue: min(model.player.time, max(0, form.comp.duration - form.comp.frame))) }

    var body: some View {
        let c = form.comp
        VStack(alignment: .leading, spacing: 14) {
            stage.frame(maxWidth: .infinity)
            strip
            HStack(spacing: 8) {
                Segments(Binding(get: { form.range != nil }, set: { on in form.range = on ? marked : nil }), [(false, "Everything"), (true, "A Part")])
                Spacer()
                Text(span).font(Theme.digits(11.5).ui).foregroundStyle(Theme.text2.ui)
            }
            notes.frame(maxHeight: .infinity, alignment: .bottom)
        }
        .onAppear { show() }
        .onChange(of: time) { show() }
        .onChange(of: form.settings.transparent) { show() }
        .onChange(of: c.duration) { show() }
    }

    /// The frame as it will be: with another shape than the project's it gets bars.
    @ViewBuilder private var stage: some View {
        if form.settings.format.hasPicture {
            let w = Double(form.plan?.width ?? form.comp.width), h = Double(form.plan?.height ?? form.comp.height), k = min(520 / max(1, w), 300 / max(1, h))
            ZStack {
                Color.black
                if form.settings.transparent { Checkers().aspectRatio(Double(max(1, form.comp.width)) / Double(max(1, form.comp.height)), contentMode: .fit) }
                if let i = preview.image { Image(decorative: i, scale: 2).resizable().interpolation(.high).aspectRatio(contentMode: .fit) }
            }
            .frame(width: max(30, w * k), height: max(20, h * k)).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.edgeSoft.ui, lineWidth: 1))
        } else { SoundBars(form: form) }
    }

    private func show() { preview.show(form.project, form.comp, at: time, transparent: form.settings.transparent) }

    /// The marked range; without one, the ten seconds around the playhead.
    private var marked: ClosedRange<Double> {
        let c = form.comp, a = c.rangeIn ?? (c.rangeOut == nil ? max(0, min(time, c.duration - 10)) : 0), b = min(c.duration, c.rangeOut ?? (c.rangeIn == nil ? a + 10 : c.duration))
        return a...max(a + c.frame, b)
    }

    private var span: String {
        let c = form.comp, a = form.range?.lowerBound ?? 0, b = form.range?.upperBound ?? c.duration
        return "\(TimeText.clock(a)) – \(TimeText.clock(b))   \(shortText(b - a)) long"
    }

    @ViewBuilder private var notes: some View {
        VStack(alignment: .leading, spacing: 5) {
            // What stops it comes first; there is room for two.
            let stops = [form.trouble, form.locked ? "Nothing can be saved in “\(form.folder.lastPathComponent)”. Choose another folder." : nil].compactMap { $0 }
            ForEach(stops, id: \.self) { note($0, "xmark.octagon.fill", Theme.bad) }
            ForEach(form.hints.prefix(2 - stops.count), id: \.self) { h in
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    note(h.text, h.warns ? "exclamationmark.triangle.fill" : "info.circle", h.warns ? Theme.warn : Theme.text3)
                    if let e = h.end { LinkButton("End with the Picture", size: 11.5) { end(at: e) } }
                }
            }
        }
    }
    /// Music gets a fade there. What else goes on just isn't exported.
    private func end(at t: Double) {
        if model.outlasts { model.endWithPicture() }
        if let p = model.project { form.changed(p, model.comp) }
        if model.comp.duration > t + model.comp.frame / 2 { form.range = (form.range?.lowerBound ?? 0)...t }
    }
    private func note(_ t: String, _ symbol: String, _ ink: NSColor) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(ink.ui)
            Text(t).font(Theme.font(11.5, 460).ui).foregroundStyle((ink == Theme.bad ? Theme.bad : Theme.text2).ui).lineSpacing(1.5).lineLimit(2).fixedSize(horizontal: false, vertical: true)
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
                ForEach([a + 4, b - 7], id: \.self) { h in Capsule().fill((form.range == nil ? Theme.text3 : Theme.accent).ui).frame(width: 3, height: 14).offset(x: h, y: 13) }
                Rectangle().fill(Theme.text.ui).frame(width: 1.5, height: 48).offset(x: min(w - 1.5, max(0, px - 0.75)), y: -4)
            }
            .contentShape(Rectangle())
            .onContinuousHover { p in
                guard grabbed == nil else { return }
                if case .active(let q) = p { look(moment(q.x, w, d)); (min(abs(q.x - a), abs(q.x - b)) < 9 ? NSCursor.resizeLeftRight : .arrow).set() } else { NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { e in
                let t = moment(e.location.x, w, d), r = form.range ?? 0...d
                look(t)
                if grabbed == nil, abs(e.translation.width) > 1 {
                    let da = abs(x(r.lowerBound) - e.startLocation.x), db = abs(x(r.upperBound) - e.startLocation.x)
                    if min(da, db) < 9 { grabbed = da <= db }
                }
                if let start = grabbed { pull(start, to: t, d) }
            }.onEnded { _ in grabbed = nil })
            .accessibilityChildren {
                HStack {
                    end("Start of the part", form.range?.lowerBound ?? 0) { pull(true, to: $0, d) }
                    end("End of the part", form.range?.upperBound ?? d) { pull(false, to: $0, d) }
                }
            }
        }
        .frame(height: 40)
    }

    /// Moves one end of the part.
    private func pull(_ start: Bool, to t: Double, _ d: Double) {
        let r = form.range ?? 0...d, f = form.comp.frame, new = start ? max(0, min(t, r.upperBound - f))...r.upperBound : r.lowerBound...min(d, max(t, r.lowerBound + f))
        // Pulled out all the way, it is everything again.
        form.range = new.lowerBound <= 0 && new.upperBound > d - f / 2 ? nil : new
    }

    /// An end of the part for VoiceOver: a tenth of a second at a time.
    private func end(_ name: String, _ t: Double, _ move: @escaping (Double) -> Void) -> some View {
        Color.clear.accessibilityElement().accessibilityLabel(name).accessibilityValue(TimeText.clock(t))
            .accessibilityAdjustableAction { d in let to = form.comp.snapToFrame(t + (d == .increment ? 0.1 : -0.1)); move(to); look(to) }
    }

    /// The end of the last frame is a good place for a range to end, but there is nothing to see any more.
    private func look(_ t: Double) { time = min(t, max(0, form.comp.duration - form.comp.frame)) }
    private func moment(_ x: CGFloat, _ w: CGFloat, _ d: Double) -> Double { form.comp.snapToFrame(min(max(0, Double(x / max(1, w)) * d), d)) }
}

/// What will be heard, for exports without a picture. The chosen part is lit.
private struct SoundBars: View {
    let form: ExportForm
    @State private var sound = SoundPreview()

    var body: some View {
        let d = max(form.comp.frame, form.comp.duration), n = SoundPreview.count, bars = sound.bars, range = form.range
        Canvas { g, size in
            let pitch: CGFloat = 4, left = (size.width - CGFloat(n) * pitch + 2) / 2
            for i in 0..<n {
                let t = (Double(i) + 0.5) / Double(n) * d, h = max(2, (i < bars.count ? CGFloat(bars[i]) : 0) * 190)
                let r = CGRect(x: left + CGFloat(i) * pitch, y: ((size.height - h) / 2).rounded(), width: 2, height: h)
                g.fill(Path(roundedRect: r, cornerRadius: 1), with: .color((range?.contains(t) ?? true ? Theme.accent : Theme.edgeHover).ui))
            }
        }
        .frame(maxWidth: .infinity).frame(height: 292).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.void.ui))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.edgeSoft.ui, lineWidth: 1))
        .onAppear { sound.show(form.project, form.comp) }.onDisappear { sound.stop() }
        .accessibilityHidden(true)
    }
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

/// Where it goes, how large it gets, and the button.
private struct ExportFooter: View {
    let model: AppModel
    @Bindable var form: ExportForm
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 10) {
            // A field sets its letters lower than Text does, until it is typed into.
            HStack(spacing: 0) {
                TextField("", text: $form.name, prompt: Text("Name").foregroundStyle(Theme.text3.ui)).textFieldStyle(.plain).font(Theme.font(12.5, 540).ui).foregroundStyle(Theme.text.ui).tint(Theme.accent.ui).focused($typing).offset(y: typing && !form.name.isEmpty ? 0 : -1.5)
                    .onSubmit { form.start(model) }.onExitCommand { model.panels.showExport = false }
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
                    Text(verbatim: form.settings.format.hasPicture ? "\(p.width) × \(p.height), \(form.kind == .frames ? "\(p.frames) pictures" : "\(p.rate.name) fps")" : shortText(p.seconds)).font(Theme.digits(10.5).ui).foregroundStyle(Theme.text3.ui)
                }
                .padding(.trailing, 6)
            }
            TextButton("Cancel", height: 28) { model.panels.showExport = false }.keyboardShortcut(.cancelAction)
            TextButton(model.exports.isBusy ? "Add to Queue" : "Export", style: .accent, height: 28) { form.start(model) }.disabled(!form.canExport).keyboardShortcut(.defaultAction)
        }
        .lineLimit(1)
    }
}
