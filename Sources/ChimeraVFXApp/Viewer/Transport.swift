import AppKit
import SwiftUI
import VFXCore
import VFXRender

/// Under the picture: the time, playing, sound. What finds no room in a narrow window is in the menu at its end.
struct TransportBar: View {
    let view: ViewerView
    let model: AppModel

    /// What there is room for, the most important last.
    private struct Room { let total, quality, extras, cuts: Bool; init(_ w: CGFloat) { total = w >= 760; quality = w >= 650; extras = w >= 560; cuts = w >= 460 } }

    var body: some View {
        GeometryReader { g in
            let r = Room(g.size.width)
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    ClockField(model: model)
                    if r.total { TotalTime(model: model) }
                }
                .fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                buttons(r)
                HStack(spacing: 2) {
                    SoundControl(player: model.player)
                    if r.quality { QualityMenu(player: model.player) }
                    if r.extras {
                        IconButton("align.horizontal.center", "Snapping on the picture (hold ⌘ while dragging to turn it off for a moment)", on: model.viewer.snapping) { model.viewer.snapping.toggle() }
                        TakeMenu(model: model)
                    }
                    IconButton(model.viewer.fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", model.viewer.fullScreen ? "Back to the editor (Esc)" : "Picture only (⇧⌘F)", glyph: 11) { model.viewer.fullScreen.toggle() }
                    if !r.quality { more(r) }
                }
                .fixedSize().frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 10).frame(width: g.size.width, height: g.size.height)
        }
        .background(Theme.panel.ui)
        .disabled(model.project == nil)
    }

    private func buttons(_ r: Room) -> some View {
        let p = model.player
        return HStack(spacing: 2) {
            if r.cuts {
                IconButton("backward.end.fill", "To the start (Home)", glyph: 11) { p.seek(0) }
                IconButton("backward.fill", "Previous cut (↑)", glyph: 11) { p.jump(-1) }
            }
            IconButton("backward.frame.fill", "Back a frame (←)", glyph: 11) { p.step(-1) }
            PlayButton(player: p)
            IconButton("forward.frame.fill", "Forward a frame (→)", glyph: 11) { p.step(1) }
            if r.cuts { IconButton("forward.fill", "Next cut (↓)", glyph: 11) { p.jump(1) } }
            IconButton("repeat", "Loop (⌘L)", on: p.loop) { p.loop.toggle() }
        }
        .fixedSize()
    }

    private func more(_ r: Room) -> some View {
        let p = model.player, v = model.viewer
        return Menu {
            if !r.cuts {
                Button("To the Start") { p.seek(0) }
                Button("Previous Cut") { p.jump(-1) }
                Button("Next Cut") { p.jump(1) }
                Divider()
            }
            QualityChoices(player: p)
            if !r.extras {
                Divider()
                Toggle("Snapping on the Picture", isOn: Binding(get: { v.snapping }, set: { v.snapping = $0 }))
                Divider()
                Button("Save Picture…") { model.savePicture() }
                Button("Copy Picture") { model.copyPicture() }
            }
        } label: { BarGlyph("ellipsis") }
        .plainMenu().frame(width: 24).help("More").accessibilityLabel("More")
    }
}

/// A symbol that opens a menu, in the look of `IconButton`.
private struct BarGlyph: View {
    let symbol: String
    @State private var over = false
    init(_ s: String) { symbol = s }
    var body: some View {
        Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle((over ? Theme.text : Theme.text2).ui)
            .frame(width: 24, height: 24).background(RoundedRectangle(cornerRadius: 6).fill((over ? Theme.hover.faded(0.7) : .clear).ui)).contentShape(Rectangle()).onHover { over = $0 }
    }
}

private struct PlayButton: View {
    let player: Player
    @State private var over = false
    var body: some View {
        Button { player.toggle() } label: {
            Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle((over ? Theme.accentBright : Theme.text).ui)
                // The triangle's weight lies left of its middle.
                .offset(x: player.playing ? 0 : 1)
                .frame(width: 34, height: 28).background(RoundedRectangle(cornerRadius: 8).fill((over ? Theme.hover : Theme.raised).ui)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.padding(.horizontal, 3).help(player.playing ? "Pause (Space)" : "Play (Space)").accessibilityLabel(player.playing ? "Pause" : "Play")
    }
}

// MARK: Time

/// Times as the transport writes them, and as people type them.
enum StageClock {
    static func show(_ t: Double, _ c: ViewerState.Clock, _ r: FrameRate) -> String {
        switch c {
        case .timecode: return TimeText.timecode(t, r)
        case .seconds: return String(format: "%.2f s", t)
        case .frames: return "\(r.nearestFrame(t))"
        }
    }

    /// "1:04:10" is minutes, seconds, frames; "90" ninety frames (or seconds, when those are what shows); "512", as in other editors,
    /// five seconds and twelve frames; "5.5s" seconds; "+12" twelve frames on from here.
    static func read(_ text: String, _ c: ViewerState.Clock, _ r: FrameRate, now: Double, length: Double) -> Double? {
        var s = text.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ",", with: ".")
        if let sign = s.first, "+-−".contains(sign) {
            s.removeFirst()
            return read(s, c, r, now: 0, length: length).map { max(0, sign == "+" ? now + $0 : now - $0) }
        }
        let base = max(1, Int(r.value.rounded()))
        /// Hours, minutes, seconds and frames, counted from the end.
        func whole(_ p: [Int]) -> Double? {
            guard p.count <= 4 else { return nil }
            let q = [Int](repeating: 0, count: 4 - p.count) + p
            return r.time(ofFrame: ((q[0] * 60 + q[1]) * 60 + q[2]) * base + q[3])
        }
        if !s.isEmpty, s.allSatisfy(\.isASCIIDigit) {
            guard s.count < 12, let n = Int(s) else { return nil }
            switch c {
            case .seconds: return Double(n)
            case .frames: return r.time(ofFrame: n)
            case .timecode:
                guard s.count > 2 else { return r.time(ofFrame: n) }
                var p: [Int] = [], rest = n
                while p.count < 3, rest > 0 { p.insert(rest % 100, at: 0); rest /= 100 }
                return whole(rest > 0 ? [rest] + p : p)
            }
        }
        if s.contains(":") || s.contains(";"), !s.contains(".") {
            let p = s.split(whereSeparator: { $0 == ":" || $0 == ";" }).map { Int($0) }
            return p.contains(where: { $0 == nil }) ? nil : whole(p.compactMap { $0 })
        }
        return TimeText.read(.string(s), rate: r, length: length)
    }
}

private extension Character { var isASCIIDigit: Bool { isASCII && isNumber } }

/// The time at the playhead. A click types another one, the menu behind it changes how times are written.
private struct ClockField: View {
    let model: AppModel
    @State private var typing = false
    @State private var text = ""
    @State private var over = false

    var body: some View {
        ZStack(alignment: .leading) {
            if typing {
                TypeLine(text: $text, font: ClockText.font, align: .left, step: { move($0) }) { finish($0) }.fixedSize(horizontal: false, vertical: true).padding(.horizontal, 5)
            } else {
                ClockText(model: model) { begin() }
            }
        }
        .frame(width: 92, height: 24)
        .background(RoundedRectangle(cornerRadius: 6).fill((typing || over ? Theme.well : .clear).ui))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder((typing ? Theme.accent : (over ? Theme.edge : .clear)).ui, lineWidth: typing ? 1.2 : 1))
        .onHover { over = $0 }
        .help("Click to go to a time: 1:04:10, 90 (frames), 5.5s, +12. Right-click for seconds or frames.")
    }

    private func begin() {
        model.player.pause()
        text = StageClock.show(model.player.time, model.viewer.clock, model.comp.rate)
        typing = true
    }

    /// Up and down while typing: a frame, ten with Shift.
    private func move(_ by: Double) {
        model.player.step(Int(by.rounded(.awayFromZero)))
        text = StageClock.show(model.player.time, model.viewer.clock, model.comp.rate)
    }

    private func finish(_ how: TypeLine.End) {
        guard typing else { return }
        typing = false
        let c = model.comp, p = model.player, now = StageClock.show(p.time, model.viewer.clock, c.rate)
        guard how != .escape, text != now else { return }
        guard let t = StageClock.read(text, model.viewer.clock, c.rate, now: p.time, length: c.duration) else { model.say("“\(text)” isn't a time. Try 1:04:10, 90 or 5.5s."); return }
        p.seek(t)
        model.timeline.reveal(p.time)
    }
}

/// The digits. Drawn by hand: they change with every frame while playing.
private struct ClockText: NSViewRepresentable {
    static let font = Theme.digits(12.5, .medium)
    let model: AppModel
    let click: () -> Void
    func makeNSView(context: Context) -> Digits { Digits(model) }
    func updateNSView(_ v: Digits, context: Context) { v.click = click }

    final class Digits: NSView {
        private let model: AppModel
        private var watcher: Watcher?
        private var text = ""
        var click: () -> Void = {}

        init(_ m: AppModel) {
            model = m
            super.init(frame: .zero)
            setAccessibilityElement(true)
            setAccessibilityRole(.staticText)
            setAccessibilityLabel("Time")
            watcher = Watcher { [weak self] in
                guard let self else { return }
                let m = self.model, t = StageClock.show(m.player.peeking ?? m.player.time, m.viewer.clock, m.comp.rate)
                if t != self.text { self.text = t; self.setAccessibilityValue(t); self.needsDisplay = true }
            }
        }
        required init?(coder: NSCoder) { fatalError("made in code") }
        override var mouseDownCanMoveWindow: Bool { false }
        override func draw(_ r: NSRect) {
            // Zeros in front say nothing: they step back.
            let s = NSMutableAttributedString(string: text, attributes: [.font: ClockText.font, .foregroundColor: Theme.text])
            if text.count > 9, let i = text.dropLast(5).firstIndex(where: { $0 != "0" && $0 != ":" }) ?? text.indices.dropLast(5).last { s.addAttribute(.foregroundColor, value: Theme.text3, range: NSRange(text.startIndex..<i, in: text)) }
            let size = s.size()
            s.draw(at: NSPoint(x: 7, y: ((bounds.height - size.height) / 2).rounded()))
        }
        override func mouseDown(with e: NSEvent) { click() }
        override func menu(for e: NSEvent) -> NSMenu? {
            let menu = NSMenu(), v = model.viewer, m = model
            for (c, n) in [(ViewerState.Clock.timecode, "Timecode"), (.seconds, "Seconds"), (.frames, "Frames")] { menu.addItem(ActionItem(n, on: { v.clock == c }) { v.clock = c }) }
            menu.addItem(.separator())
            menu.addItem(ActionItem("Copy Time") { let b = AppModel.clipboard; b.clearContents(); b.setString(StageClock.show(m.player.time, v.clock, m.comp.rate), forType: .string) })
            return menu
        }
    }
}

private struct TotalTime: View {
    let model: AppModel
    var body: some View {
        Text(StageClock.show(model.player.duration, model.viewer.clock, model.comp.rate)).font(Theme.digits(11.5).ui).foregroundStyle(Theme.text3.ui).lineLimit(1).fixedSize().help("How long the composition is")
    }
}

// MARK: Sound

/// How loud it is. Over the meter the pointer finds a slider.
private struct SoundControl: View {
    let player: Player
    @State private var over = false
    @State private var dragging = false
    /// What comes back when the sound is turned on again.
    @State private var before = 1.0

    var body: some View {
        let v = player.volume, slides = over || dragging
        HStack(spacing: 2) {
            IconButton(v <= 0 ? "speaker.slash.fill" : (v < 0.34 ? "speaker.wave.1.fill" : (v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill")), v <= 0 ? "Turn the sound on" : "Turn the sound off", glyph: 11, tint: v <= 0 ? Theme.warn : Theme.text2) {
                if v > 0 { before = v; player.volume = 0 } else { player.volume = before > 0 ? before : 1 }
            }
            ZStack {
                LevelBars(player: player).frame(height: 9).padding(.horizontal, 3).opacity(slides ? 0 : 1)
                if slides {
                    SlideBar(v, in: 0...1, origin: nil) { x, end in dragging = !end; player.volume = x }
                        .help("Volume \(Int((v * 100).rounded())) %")
                }
            }
            .frame(width: 58, height: 24)
        }
        .contentShape(Rectangle())
        .onHover { over = $0 }
    }
}

/// Two bars that show how loud the left and right sides are, with a mark at the loudest moment.
private struct LevelBars: NSViewRepresentable {
    let player: Player
    func makeNSView(context: Context) -> Bars { Bars(player) }
    func updateNSView(_ v: Bars, context: Context) {}

    final class Bars: NSView {
        private let player: Player
        private var watcher: Watcher?
        private var timer: Timer?
        private var sides: [(track: CALayer, bar: CAGradientLayer, cover: CALayer, peak: CALayer)] = []
        /// 0…1 along the bar, and until when the mark stays.
        private var level = [0.0, 0.0], top = [0.0, 0.0], hold = [0.0, 0.0], last = 0.0

        init(_ p: Player) {
            player = p
            super.init(frame: .zero)
            wantsLayer = true
            for _ in 0..<2 {
                let track = CALayer(), bar = CAGradientLayer(), cover = CALayer(), peak = CALayer()
                track.backgroundColor = Theme.edge.cgColor
                bar.colors = [Theme.accentDeep, Theme.accent, Theme.warn, Theme.bad].map(\.cgColor)
                bar.locations = [0, 0.72, 0.9, 1]
                bar.startPoint = CGPoint(x: 0, y: 0.5); bar.endPoint = CGPoint(x: 1, y: 0.5)
                cover.backgroundColor = NSColor.black.cgColor
                bar.mask = cover
                peak.backgroundColor = Theme.text.cgColor
                peak.opacity = 0
                for l in [track, bar, peak] { layer?.addSublayer(l) }
                sides.append((track, bar, cover, peak))
            }
            watcher = Watcher { [weak self] in if self?.player.playing ?? false { self?.start() } }
        }
        required init?(coder: NSCoder) { fatalError("made in code") }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (i, s) in sides.enumerated() {
                let r = CGRect(x: 0, y: bounds.height - 3.5 - CGFloat(i) * 5.5, width: bounds.width, height: 3.5)
                for l in [s.track, s.bar] { l.frame = r; l.cornerRadius = 1.5; l.masksToBounds = true }
            }
            CATransaction.commit()
            show()
        }

        private func start() {
            guard timer == nil else { return }
            last = CACurrentMediaTime()
            let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            // Also while something is dragged.
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }

        private func tick() {
            let now = CACurrentMediaTime(), passed = now - last, l = player.playing ? player.sound.levels : (0, 0)
            last = now
            for (i, v) in [l.0, l.1].enumerated() {
                // 54 decibels lie on the bar.
                let new = v > 0.002 ? (20 * log10(Double(v)) / 54 + 1).clamped(0, 1) : 0
                level[i] = max(new, level[i] - passed * 0.9)
                if level[i] >= top[i] { top[i] = level[i]; hold[i] = now + 1.2 } else if now > hold[i] { top[i] = max(level[i], top[i] - passed * 0.8) }
            }
            show()
            if !player.playing, level.allSatisfy({ $0 <= 0 }), top.allSatisfy({ $0 <= 0 }) { timer?.invalidate(); timer = nil }
        }

        private func show() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (i, s) in sides.enumerated() {
                let w = bounds.width, h = s.track.frame.height
                s.cover.frame = CGRect(x: 0, y: 0, width: w * CGFloat(level[i]), height: h)
                s.peak.frame = CGRect(x: min(w - 1.5, w * CGFloat(top[i])), y: s.track.frame.minY, width: 1.5, height: h)
                s.peak.opacity = top[i] > 0.01 ? 0.9 : 0
            }
            CATransaction.commit()
        }
    }
}

// MARK: Quality

private struct QualityChoices: View {
    let player: Player
    var body: some View {
        ForEach(Player.Quality.allCases, id: \.self) { q in
            Toggle(q == .auto ? "Auto: as sharp as it plays smoothly" : (q == .full ? "Full" : (q == .half ? "Half" : "Quarter")), isOn: Binding(get: { player.quality == q }, set: { if $0 { player.quality = q } }))
        }
    }
}

/// How sharp the picture is while playing: "Auto · 80 %" is what this Mac manages right now.
private struct QualityMenu: View {
    let player: Player
    @State private var over = false
    var body: some View {
        Menu { QualityChoices(player: player) } label: {
            HStack(spacing: 4) {
                Text(player.quality.name).font(Theme.font(11, 540).ui)
                if player.quality == .auto {
                    TimelineView(.animation(minimumInterval: 0.5, paused: !player.playing)) { _ in Text("\(Int((player.screen.ease * 100).rounded())) %").font(Theme.digits(11).ui).foregroundStyle((player.screen.ease < 0.99 ? Theme.warn : Theme.text3).ui) }
                }
            }
            .foregroundStyle((over ? Theme.text : Theme.text2).ui).lineLimit(1)
            .padding(.horizontal, 6).frame(width: 82, height: 24)
            .background(RoundedRectangle(cornerRadius: 6).fill((over ? Theme.hover.faded(0.7) : .clear).ui)).contentShape(Rectangle())
        }
        .plainMenu().fixedSize().onHover { over = $0 }
        .help("How sharp the picture is while playing. Auto lowers it when this Mac can't keep up.").accessibilityLabel("Playback quality")
    }
}

// MARK: Taking pictures

private struct TakeMenu: View {
    let model: AppModel
    var body: some View {
        Menu {
            Button("Save Picture…") { model.savePicture() }
            Button("Copy Picture") { model.copyPicture() }
        } label: { BarGlyph("camera") }
        .plainMenu().frame(width: 24).help("Save or copy this frame").accessibilityLabel("Save or copy this frame")
    }
}

extension AppModel {
    /// This frame at its full size, worked out in the background by an engine of its own.
    func takePicture(_ done: @escaping @MainActor (CGImage) -> Void) {
        guard let p = project else { return }
        let c = compID, t = StageScene.shown(self), clear = viewer.checker, engine = RenderEngine(media: media, sound: mixer, subjects: subjects)
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { try engine.image(p, comp: c, at: t, transparent: clear).image }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in do { done(try r.get()) } catch { self?.say(error.localizedDescription, bad: true) } } }
        }
    }

    func copyPicture() {
        takePicture { [weak self] i in
            guard let png = NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) else { self?.say("The picture couldn't be copied.", bad: true); return }
            let b = AppModel.clipboard
            b.clearContents()
            b.setData(png, forType: .png)
            self?.say("Copied this frame, \(i.width) × \(i.height)")
        }
    }

    func savePicture() {
        guard let p = project else { return }
        let time = TimeText.timecode(StageScene.shown(self), comp.rate).replacingOccurrences(of: ":", with: "."), panel = NSSavePanel()
        panel.nameFieldStringValue = "\(p.name.replacingOccurrences(of: "/", with: "-")) \(time).png"
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.message = "This frame as a picture"
        guard panel.runModal() == .OK, let u = panel.url else { return }
        savePicture(to: u)
    }

    func savePicture(to u: URL) {
        takePicture { [weak self] i in
            self?.attempt {
                try RenderEngine.write(i, to: u)
                self?.say("Saved \(u.lastPathComponent)", [.init(title: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }])
            }
        }
    }
}
