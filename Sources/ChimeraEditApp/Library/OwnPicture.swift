import AppKit
import CryptoKit
import EditCore
import EditRender

/// A clip alone in a frame of its own size, ready to be drawn.
struct OwnShot: Sendable {
    let project: Project
    let comp: ID
    let time: Double
    let width: Int
    /// What is clear in the clip stays clear, so effects can work around its edges.
    let clear: Bool

    /// The clip as it looks at a time of its composition, straight and full size, however it is placed in the picture. nil for sound and helpers.
    init?(_ k: Clip, in p: Project, comp c: Comp, at time: Double) {
        guard k.kind.isVisual else { return nil }
        self.time = time.clamped(k.start, max(k.start, k.end - c.frame))
        // An adjustment clip has no picture: what it changes does.
        if k.kind == .adjustment {
            var q = p
            _ = q.edit(c.id) { c in if let i = c.index(k.id) { c.clips[i] = k } }
            project = q; comp = c.id; width = c.width; clear = false
            return
        }
        var one = k, frame = c
        for s in ClipProps.transform { one.props[s.id] = nil }
        one.parent = nil; one.matte = nil; one.transitionIn = nil; one.transitionOut = nil; one.enabled = true; one.blend = .normal; one.lane = 0; one.fit = .fill
        frame.id = "library"; frame.markers = []; frame.lanes = [:]; frame.clips = [one]
        var size = c.size
        switch k.kind {
        case .video, .image: if let m = p.item(k.media), m.width > 0, m.height > 0 { size = Vec2(Double(m.width), Double(m.height)) }
        case .comp: if let n = p.comp(k.comp) { size = n.size }
        case .text, .shape:
            guard let s = Stage.size(one, Evaluator(project: p, comp: frame), at: self.time - k.start) else { return nil }
            // Air around it, in the shape of a thumbnail.
            let w = max(s.x * 1.3, s.y * 1.5 * 16 / 9)
            size = Vec2(w, w * 9 / 16)
        default: break
        }
        clear = true
        // The short side stays as it was, so effects keep their size.
        let grow = k.kind == .text || k.kind == .shape ? 1 : Double(min(c.width, c.height)) / max(1, min(size.x, size.y))
        frame.width = Int((size.x * grow).rounded().clamped(16, 8192))
        frame.height = Int((size.y * grow).rounded().clamped(16, 8192))
        width = frame.width
        var q = p
        q.comps.append(frame)
        project = q
        comp = frame.id
    }
}

/// Keeps the picture effects are shown on up to date: the clip they would go on, as it looks at the playhead, once things have been quiet for a moment.
@MainActor
final class OwnPicture {
    private(set) var backdrop = Backdrop.scene
    /// The picture changed.
    var changed: () -> Void = {}
    private let state: LibraryState
    private let painter = CardPainter()
    private let queue = DispatchQueue(label: "chimeraedit.library.shot", qos: .utility)
    private var watcher: Watcher?
    private var waiting: DispatchWorkItem?
    private var turn = 0
    /// A few of its pixels, to tell a new picture from one that hardly changed.
    private var tiny: [UInt8] = []
    /// The clip and the project it was taken from.
    private var source: (clip: Clip, media: ID?, time: Double)?

    init(_ s: LibraryState) {
        state = s
        watcher = Watcher { [weak self] in
            guard let self else { return }
            let m = self.state.model
            _ = m.revision; _ = m.selection; _ = m.player.calm; _ = m.compID
            // In the media tab only a search shows cards that use it, and playing comes first.
            let wanted = self.state.own && m.panels.showLibrary && (self.state.tab != .media || self.state.searching) && !m.player.playing
            self.waiting?.cancel()
            if !self.state.own { self.show(.scene, []) }
            guard wanted else { return }
            let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.take() } }
            self.waiting = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
        }
    }

    private func take() {
        let m = state.model
        guard let p = m.project else { return }
        // Of several, the one the viewer shows.
        let all = m.aimed.filter(\.kind.isVisual)
        var clip = all.first { $0.contains(m.player.time) } ?? all.first
        // A look takes the place of the one the clip has: they are all shown on the footage itself.
        if state.tab == .looks { clip = clip?.ungraded }
        guard let k = clip, let shot = OwnShot(k, in: p, comp: m.comp, at: m.player.time) else { source = nil; show(.scene, []); return }
        if let s = source, s.clip == k, abs(s.time - shot.time) < 0.02, k.kind != .adjustment, k.kind != .comp { return }
        source = (k, k.media, shot.time)
        turn += 1
        let turn = turn, painter = painter
        queue.async {
            let picture = autoreleasepool { try? painter.picture(shot) }
            let tiny = picture.map { CardPainter.sample($0) } ?? [], key = picture.map(OwnPicture.name) ?? ""
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                guard let self, self.turn == turn, self.state.own else { return }
                // Black frames and plain colors would show nothing.
                guard let picture, !CardPainter.plain(tiny) else { self.show(.scene, []); return }
                if self.backdrop.picture != nil, CardPainter.difference(tiny, self.tiny) < 3 { return }
                self.show(Backdrop(key: key, picture: picture), tiny)
            } }
        }
    }

    private func show(_ b: Backdrop, _ t: [UInt8]) {
        tiny = t
        if b.picture == nil { source = nil; turn += 1 }
        guard b.key != backdrop.key else { return }
        backdrop = b
        changed()
    }

    nonisolated private static func name(_ i: CGImage) -> String {
        guard let d = i.dataProvider?.data as Data? else { return UUID().uuidString }
        return SHA256.hash(data: d).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
