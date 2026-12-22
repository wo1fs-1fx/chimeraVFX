import AppKit
import AVFoundation
import VFXCore
import VFXRender

/// What the project's files look like in the library: a picture or a waveform, the moment under the pointer, the parts that are used,
/// and one of them playing in place.
@MainActor
final class FilePictures {
    private static let height = CardPainter.height
    private let state: LibraryState
    /// A file has a new picture.
    var arrived: (ID) -> Void = { _ in }
    private var posters: [String: CGImage] = [:]
    private var asked: Set<String> = []
    private var usage: [ID: [ClosedRange<Double>]] = [:]
    private var watchers: [Watcher] = []
    private var counting: DispatchWorkItem?
    private let queue = DispatchQueue(label: "vfx.library.waves", qos: .utility)

    private var over: (id: ID, face: CardFace, time: Double)?
    private var show: (id: ID, face: CardFace, player: AVPlayer, watch: Any?)?

    init(_ s: LibraryState) {
        state = s
        watchers = [
            // Which parts of the files are used: counted once things have been quiet for a moment.
            Watcher { [weak self] in
                guard let self else { return }
                _ = self.state.model.revision
                guard self.state.tab == .media else { return }
                self.counting?.cancel()
                let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.count() } }
                self.counting = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
            },
            Watcher { [weak self] in if self?.state.model.player.playing ?? false { self?.stop() } },
        ]
    }

    private var project: Project? { state.model.project }
    private func key(_ m: MediaItem) -> String { "\(m.id) \(m.path)" }

    // MARK: Pictures

    func poster(_ id: ID) -> CGImage? { project?.item(id).flatMap { posters[key($0)] } }

    func want(_ ids: [ID]) {
        guard let p = project else { return }
        for id in ids {
            guard let m = p.item(id), !asked.contains(key(m)), !state.missing.contains(id) else { continue }
            let k = key(m)
            asked.insert(k)
            if m.kind == .audio { wave(m, k); continue }
            let whole = Filmstrips.poster
            if let i = Filmstrips.shared.cached(m, project: p.id, at: whole, height: FilePictures.height) { posters[k] = i; arrived(id); continue }
            Filmstrips.shared.request(m, project: p.id, at: whole, height: FilePictures.height) { [weak self] in
                guard let self, let i = Filmstrips.shared.cached(m, project: p.id, at: whole, height: FilePictures.height) else { return }
                self.posters[k] = i
                self.arrived(id)
            }
        }
    }

    private func wave(_ m: MediaItem, _ k: String) {
        guard let p = project else { return }
        let id = m.id, project = p.id
        let color = (Theme.kinds[.audio]?.edge ?? Theme.ice).cgColor, ground = (Theme.kinds[.audio]?.body ?? Theme.raised).cgColor
        queue.async {
            guard let w = Waveforms.shared.cached(m, project: project) ?? (try? Waveforms.shared.load(m, project: project)), let i = FilePictures.draw(w, color, ground) else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.posters[k] = i; self?.arrived(id) } }
        }
    }

    /// Bars around the middle, as loud as the file is there.
    nonisolated private static func draw(_ w: Waveform, _ color: CGColor, _ ground: CGColor) -> CGImage? {
        let wide = CardPainter.width, high = CardPainter.height, step = 6
        guard !w.peaks.isEmpty, let c = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        c.setFillColor(ground)
        c.fill(CGRect(x: 0, y: 0, width: wide, height: high))
        c.setFillColor(color)
        let bars = wide / step, top = max(0.05, w.peaks.max() ?? 1)
        for i in 0..<bars {
            let a = i * w.peaks.count / bars, b = max(a + 1, (i + 1) * w.peaks.count / bars)
            let loud = CGFloat((w.peaks[a..<min(b, w.peaks.count)].max() ?? 0) / top), h = max(3, loud * CGFloat(high) * 0.62)
            c.addPath(CGPath(roundedRect: CGRect(x: CGFloat(i * step) + 1.5, y: (CGFloat(high) - h) / 2, width: 3, height: h), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
        }
        c.fillPath()
        return c.makeImage()
    }

    // MARK: What is used

    func used(_ id: ID) -> [ClosedRange<Double>] { usage[id] ?? [] }

    private func count() {
        guard let p = project else { return }
        var found: [ID: [ClosedRange<Double>]] = [:]
        for k in p.comps.flatMap(\.clips) {
            guard let id = k.media, let m = p.item(id) else { continue }
            guard m.duration > 0, k.props["timeRemap"]?.keys.isEmpty ?? true else { found[id, default: []].append(0...1); continue }
            let a = (k.sourceIn / m.duration).clamped(0, 1), b = ((k.sourceIn + k.sourceDuration) / m.duration).clamped(0, 1)
            found[id, default: []].append(min(a, b)...max(a, b))
        }
        for (id, list) in found {
            // Overlapping parts become one.
            var out: [ClosedRange<Double>] = []
            for r in list.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                if let l = out.last, r.lowerBound <= l.upperBound + 0.002 { out[out.count - 1] = l.lowerBound...max(l.upperBound, r.upperBound) } else { out.append(r) }
            }
            found[id] = out
        }
        let changed = Set(found.keys).union(usage.keys).filter { found[$0] != usage[$0] }
        usage = found
        for id in changed { arrived(id) }
    }

    // MARK: Under the pointer

    /// Shows the moment of a video or a sound at `x`, 0…1 across its picture.
    func point(_ id: ID, _ f: CardFace, at x: CGFloat) {
        guard let p = project, let m = p.item(id), m.kind != .image, m.duration > 0, !state.missing.contains(id), show == nil else { return }
        let t = Double(x) * m.duration
        over = (id, f, t)
        f.mark(x)
        f.note(MediaWords.length(t))
        guard m.kind == .video else { return }
        if let i = Filmstrips.shared.cached(m, project: p.id, at: t, height: FilePictures.height) { f.move(i) }
        Filmstrips.shared.request(m, project: p.id, at: t, height: FilePictures.height) { [weak self] in
            guard let self, let o = self.over, o.id == id, let i = Filmstrips.shared.cached(m, project: p.id, at: o.time, height: FilePictures.height) else { return }
            o.face.move(i)
        }
    }

    func leave() {
        over?.face.rest()
        over = nil
    }

    // MARK: Playing in place

    var playing: Bool { show != nil }

    func toggle(_ id: ID, _ f: CardFace) {
        if let s = show { stop(); if s.id == id { return } }
        guard let p = project, let m = p.item(id), m.kind != .image, let u = Places.file(m, project: p.id) else { return }
        leave()
        state.model.player.pause()
        let player = AVPlayer(url: u)
        // Test runs stay silent.
        player.volume = Saved.testing ? 0 : Float(state.model.player.volume)
        if m.kind == .video {
            let l = AVPlayerLayer(player: player)
            l.frame = f.stage.bounds
            l.videoGravity = .resizeAspect
            f.stage.backgroundColor = .black
            f.stage.addSublayer(l)
            f.stage.isHidden = false
        }
        let long = max(0.01, m.duration)
        let watch = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self, weak f] t in MainActor.assumeIsolated {
            guard let self, self.show != nil else { return }
            f?.mark(CGFloat((t.seconds / long).clamped(0, 1)))
            f?.note(MediaWords.length(t.seconds))
            if t.seconds >= long - 0.04 { self.stop() }
        } }
        show = (id, f, player, watch)
        player.play()
    }

    func stop() {
        guard let s = show else { return }
        show = nil
        s.player.pause()
        if let w = s.watch { s.player.removeTimeObserver(w) }
        s.face.rest()
    }
}

/// Files in words.
enum MediaWords {
    static func symbol(_ k: MediaKind) -> String { k == .video ? "film" : (k == .image ? "photo" : "waveform") }
    static func plural(_ k: MediaKind) -> String { k == .video ? "Video" : (k == .image ? "Pictures" : "Sound") }

    /// "0:07", "1:02:45".
    static func length(_ t: Double) -> String {
        let s = Int(max(0, t).rounded(.down)), h = s / 3600
        return h > 0 ? String(format: "%d:%02d:%02d", h, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "1920 × 1080 · 30 fps · H.264 · 24 MB".
    static func about(_ m: MediaItem) -> String {
        var parts: [String] = []
        if m.width > 0, m.height > 0 { parts.append("\(m.width) × \(m.height)") }
        if m.kind == .video, m.fps > 0 { parts.append("\(FrameRate(m.fps).name) fps") }
        if let c = m.codec, !c.isEmpty { parts.append(c) }
        if m.hdr { parts.append("HDR") }
        if m.kind == .video, !m.hasAudio { parts.append("no sound") }
        if let b = m.bpm { parts.append("\(Int(b.rounded())) BPM") }
        if let b = m.bytes, b > 0 { parts.append(ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file)) }
        let text = parts.joined(separator: " · ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// "1 video, 4 pictures · 0:26 · 3.9 MB".
    static func about(_ list: [MediaItem]) -> String {
        let kinds = MediaKind.allCases.compactMap { k -> String? in
            let n = list.filter { $0.kind == k }.count, one = [MediaKind.video: "video", .image: "picture", .audio: "sound"][k] ?? ""
            return n == 0 ? nil : "\(n) \(one)\(n == 1 ? "" : "s")"
        }
        let long = list.reduce(0) { $0 + $1.duration }, bytes = list.reduce(0) { $0 + ($1.bytes ?? 0) }
        return [kinds.joined(separator: ", "), long > 0 ? length(long) : "", bytes > 0 ? ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Library items in words an agent can work with.
@MainActor
enum AgentWords {
    static func describe(_ item: LibraryItem, file: MediaItem?) -> String {
        if let m = file { return "chimeraVFX media “\(m.name)”: \(json(["media": .string(m.id), "path": .string(m.path), "kind": .string(m.kind.rawValue), "seconds": .number(m.duration)]))\n\(MediaWords.about(m))" }
        guard let d = item.def else {
            let c = Catalog.card(item, on: "copy")
            var o: [String: JSON] = [String(item.key.prefix { $0 != ":" }): .string(item.name)]
            if case .stack(let id) = item, let s = PresetRegistry.shared.stacks.first(where: { $0.id == id }) { o["effects"] = .array(s.effects.map { .object(["type": .string($0.type), "params": .object($0.params.mapValues(\.json))]) }) }
            return "chimeraVFX “\(c?.name ?? item.name)”: \(json(o))\n\(c?.about ?? "")"
        }
        let values = d.presets.first { $0.id == item.preset }?.values ?? [:]
        let params = Dictionary(d.params.map { ($0.id, (values[$0.id] ?? $0.def).json) }, uniquingKeysWith: { a, _ in a })
        let rows = d.params.map { p -> String in
            var s = "- \(p.id): \(p.name)"
            if let r = p.range, abs(r.upperBound) < 30_000 { s += ", \(r.lowerBound.short) to \(r.upperBound.short)\(p.unit.rawValue.isEmpty ? "" : " " + p.unit.rawValue)" }
            if !p.options.isEmpty { s += ", one of " + p.options.map(\.id).joined(separator: ", ") }
            return s + (p.help.isEmpty ? "" : ". \(p.help)")
        }
        let head = "chimeraVFX \(d.kind == .filter ? "effect" : d.kind.rawValue) “\(d.name)”: \(json(["type": .string(d.id), "params": .object(params)]))"
        let presets = d.presets.isEmpty ? [] : ["Presets: " + d.presets.map(\.id).joined(separator: ", ")]
        return ([head, d.about] + rows + presets).joined(separator: "\n")
    }

    private static func json(_ o: [String: JSON]) -> String { JSON.object(o).string() }
}
