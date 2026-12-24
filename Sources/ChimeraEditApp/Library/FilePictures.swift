import AppKit
import AVFoundation
import EditCore
import EditRender

/// What the project's files look like in the library: a picture or a waveform, the moment under the pointer, the parts that are used and
/// the one that is marked. The viewer shows that moment large, and plays the file.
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
    private let queue = DispatchQueue(label: "chimeraedit.library.waves", qos: .utility)

    // (A card that is scrolled away has no face.)
    private var over: (id: ID, face: CardFace?, time: Double)?
    /// What plays: a film, or a picture that moves.
    private var show: (id: ID, face: CardFace?, time: () -> Double, end: () -> Void)?

    init(_ s: LibraryState) {
        state = s
        watchers = [
            // Which parts of the files are used: counted once things have been quiet for a moment.
            Watcher { [weak self] in
                guard let self else { return }
                _ = self.state.model.revision
                guard self.state.tab == .media || self.state.searching else { return }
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

    func askAgain() { asked = [] }

    func want(_ ids: [ID]) {
        guard let p = project else { return }
        for id in ids {
            guard let m = p.item(id), !asked.contains(key(m)), !state.missing.contains(id) else { continue }
            let k = key(m)
            asked.insert(k)
            if m.kind == .audio { wave(m, k); continue }
            let whole = Filmstrips.poster
            // (What is there can be a picture of another size or moment. Then the right one follows.)
            if let i = Filmstrips.shared.cached(m, project: p.id, at: whole, height: FilePictures.height) { posters[k] = i; arrived(id) }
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

    /// Shows a moment of a video or a sound.
    func point(_ id: ID, _ f: CardFace?, at t: Double) {
        guard let p = project, let m = p.item(id), !state.missing.contains(id), show == nil else { return }
        over = (id, f, t)
        look()
        guard m.duration > 0 else { return }
        stand(id, f, t, m.duration)
        guard m.kind == .video, let f else { return }
        if let i = Filmstrips.shared.cached(m, project: p.id, at: t, height: FilePictures.height) { f.move(i) }
        Filmstrips.shared.request(m, project: p.id, at: t, height: FilePictures.height) { [weak self] in
            guard let self, let o = self.over, o.id == id, let i = Filmstrips.shared.cached(m, project: p.id, at: o.time, height: FilePictures.height) else { return }
            o.face?.move(i)
        }
    }

    func leave() {
        over?.face?.rest()
        over = nil
        if show == nil, state.moment != nil { state.moment = nil }
        coming?.cancel()
        coming = nil
        // (Between two cards is a gap, where the composition would flash up.)
        if going == nil, show == nil, state.model.player.looking != nil { going = later(0.25) { [weak self] in self?.going = nil; self?.state.model.player.look(at: nil) } }
    }

    /// Until the viewer shows what the pointer is on, and until it shows the composition again.
    private var coming: DispatchWorkItem?, going: DispatchWorkItem?

    /// The viewer shows it too, once the pointer has been on files for a moment: on its way across the library it changes nothing.
    private func look() {
        going?.cancel()
        going = nil
        if state.model.player.looking != nil { lookNow() } else if coming == nil { coming = later(0.12) { [weak self] in self?.coming = nil; self?.lookNow() } }
    }
    private func lookNow() { state.model.player.look(at: over.flatMap { project?.item($0.id) }.flatMap { $0.kind == .audio ? nil : $0 }, over?.time ?? 0) }

    private func later(_ s: Double, _ f: @escaping @MainActor () -> Void) -> DispatchWorkItem {
        let w = DispatchWorkItem { MainActor.assumeIsolated(f) }
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
        return w
    }

    /// The file people look at and its moment that shows: where it plays, or under the pointer.
    var now: (id: ID, time: Double)? { show.map { ($0.id, $0.time()) } ?? over.map { ($0.id, $0.time) } }

    /// The part of a file that is marked, 0…1, and how long it is.
    func part(_ id: ID) -> CardFace.Part? {
        guard state.model.parts[id] != nil, let m = project?.item(id), m.duration > 0 else { return nil }
        let p = state.model.part(of: m)
        return .init(range: p.lowerBound / m.duration...p.upperBound / m.duration, length: MediaWords.exact(p.upperBound - p.lowerBound))
    }

    // MARK: Playing

    var playing: Bool { show != nil }

    /// Plays a file from the moment under the pointer, or from where its marked part starts. That part ends where it ends.
    func toggle(_ id: ID, _ f: CardFace?) {
        if let s = show { stop(); if s.id == id { return } }
        guard let p = project, let m = p.item(id), m.kind != .image, !state.missing.contains(id) else { return }
        let part = state.model.part(of: m), long = max(0.01, m.duration), at = over.flatMap { $0.id == id ? $0.time : nil } ?? part.lowerBound
        let from = at < long - 0.1 ? at : 0, end = from < part.upperBound - 0.1 ? part.upperBound : long
        state.model.player.pause()
        state.plays = true
        let passed = { [weak self] (t: Double) in
            guard let self, self.show != nil else { return }
            self.stand(id, f, t, long)
            if t >= end - 0.04 { self.stop() }
        }
        guard let film = MediaProbe.film(m, project: p.id) else {
            // The viewer goes through its pictures.
            let start = CACurrentMediaTime() - from, now = { CACurrentMediaTime() - start }
            let clock = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.state.model.player.look(at: m, min(now(), long)); passed(now()) } }
            show = (id, f, now, clock.invalidate)
            return RunLoop.main.add(clock, forMode: .common)
        }
        let player = AVPlayer(playerItem: film), main = state.model.player
        // As loud as the slider says, also when it is moved now. Test runs stay silent.
        let loud = { [weak player] in player?.volume = Saved.testing ? 0 : Float(main.volume) }
        loud()
        if from > 0 { player.seek(to: CMTime(seconds: from, preferredTimescale: 6000), toleranceBefore: .zero, toleranceAfter: .zero) }
        if m.kind == .video { f?.move(nil); state.model.viewer.film = player }
        let watch = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { t in MainActor.assumeIsolated { loud(); passed(t.seconds) } }
        show = (id, f, { player.currentTime().seconds }, { player.pause(); player.removeTimeObserver(watch) })
        player.play()
    }

    private func stand(_ id: ID, _ f: CardFace?, _ t: Double, _ long: Double) {
        f?.mark(CGFloat((t / long).clamped(0, 1)))
        f?.note(MediaWords.exact(t))
        state.moment = .init(file: id, time: t)
    }

    func stop() {
        guard let s = show else { return }
        let t = s.time()
        show = nil
        s.end()
        state.plays = false
        state.model.viewer.film = nil
        // Under the pointer it stands where it stopped: O marks its end there.
        if over?.id == s.id { over?.time = min(t, project?.item(s.id)?.duration ?? t) } else { s.face?.rest(); state.moment = nil }
        lookNow()
    }
}
