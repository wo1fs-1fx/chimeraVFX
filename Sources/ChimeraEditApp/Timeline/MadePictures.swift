import AppKit
import EditCore
import EditRender

/// Small pictures of clips that make their own (gradients, noise, fire), for the timeline: drawn in the background with an engine of its
/// own, one after another, only those somebody looked at, and never while something plays.
@MainActor
final class MadePictures {
    /// A new picture of this clip can be shown.
    var changed: @MainActor (ID) -> Void = { _ in }
    var rests: @MainActor () -> Bool = { false }

    private struct Wish: Hashable { let clip: ID; let look: Int; let n: Int; let step: Double; let height: Int }
    private struct Order: @unchecked Sendable { let wish: Wish; let project: Project; let t: Double }
    private var kept: [Wish: CGImage] = [:]
    /// The newest one comes first, and each only once.
    private var orders: [Order] = []
    /// The picture a clip had last stands in for those that aren't there yet: while a color is dragged nothing flickers.
    private var last: [ID: (look: Int, picture: CGImage)] = [:]
    /// Since when a clip has had its present look.
    private var since: [ID: (look: Int, t: Double)] = [:]
    private var busy = false
    private let bench = Bench()

    /// A clip's picture at one of its moments. `spacing` is how much time lies between two pictures.
    func picture(_ b: Block, _ p: Project, _ c: Comp, at t: Double, spacing: Double, height: CGFloat) -> CGImage? {
        let step = b.stands ? 0 : max(c.frame, exp2(log2(max(1e-3, spacing)).rounded(.down)))
        let w = Wish(clip: b.clip.id, look: b.look, n: step == 0 ? 0 : Int((t / step).rounded()), step: step, height: max(8, Int((height * Ink.scale).rounded())))
        if let i = kept[w] { return i }
        if since[w.clip]?.look != w.look { since[w.clip] = (w.look, CACurrentMediaTime()); orders.removeAll { $0.wish.clip == w.clip } }
        if !orders.contains(where: { $0.wish == w }) {
            orders.append(Order(wish: w, project: MadePictures.alone(b.clip, c, p), t: min(Double(w.n) * step, max(0, b.clip.duration - c.frame))))
            if orders.count > 80 { orders.removeFirst() }
            if orders.count == 1 { DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.next() } } }
        }
        return last[w.clip]?.picture
    }

    /// The clip by itself, over the whole frame: where it lies on the picture doesn't matter here.
    private static func alone(_ k: Clip, _ c: Comp, _ p: Project) -> Project {
        var one = Clip(id: k.id, kind: k.kind, duration: k.duration), room = c, only = p
        one.effects = k.effects
        one.props["color"] = k.props["color"]
        room.clips = [one]; room.markers = []; room.lanes = [:]; room.magnetic = false
        only.comps = [room]; only.main = room.id; only.log = []
        return only
    }

    private func next() {
        guard !busy, !orders.isEmpty else { return }
        // While somebody turns its settings a clip gets a new look with every step; only one that stays is worth a picture.
        let now = CACurrentMediaTime()
        guard !rests(), let i = orders.lastIndex(where: { o in last[o.wish.clip] == nil || now - (since[o.wish.clip]?.t ?? 0) > 0.25 }) else {
            busy = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in MainActor.assumeIsolated { self?.busy = false; self?.next() } }
            return
        }
        let o = orders.remove(at: i)
        busy = true
        bench.queue.async { [bench] in
            let i = bench.draw(o.project, at: o.t, height: o.wish.height)
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated {
                guard let self else { return }
                self.busy = false
                if let i, let p = Strips.turned(i, o.wish.height) {
                    if self.kept.count > 240 { self.kept = [:] }
                    self.kept[o.wish] = p
                    self.last[o.wish.clip] = (o.wish.look, p)
                    self.changed(o.wish.clip)
                }
                self.next()
            } }
        }
    }

    private final class Bench: @unchecked Sendable {
        let queue = DispatchQueue(label: "chimeraedit.timeline.pictures", qos: .utility)
        private lazy var engine = RenderEngine()
        func draw(_ p: Project, at t: Double, height: Int) -> CGImage? {
            (try? engine.render(p, at: t, scale: Double(height) / Double(max(1, p.mainComp.height)), draft: true)).flatMap { RenderEngine.image($0.texture) }
        }
    }
}
