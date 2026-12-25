import AppKit
import EditCore
import EditRender

/// Brings the card under the pointer to life, and after a moment tries it on the clip in the viewer. One card at a time.
@MainActor
final class LivePreview {
    private let state: LibraryState
    private let own: OwnPicture
    private let painter = CardPainter()
    private let queue = DispatchQueue(label: "chimeraedit.library.live", qos: .userInitiated)
    private(set) var card: Card?
    private weak var face: CardFace?
    private var item: LibraryItem?
    private var manner = CardManner.compares
    /// The pointer, 0…1 across the picture.
    private var x: CGFloat = 0
    /// Goes up with every card, so late pictures of the last one are thrown away.
    private var turn = 0
    private var clock: Timer?
    private var began = 0.0
    private var drawing = false, again = false
    /// The picture without the effect, for comparing.
    private var plain: CGImage?
    private var trial: DispatchWorkItem?, trying = false
    /// The card has shown it: its shaders are compiled.
    private var seen = false
    /// After something was used its card keeps still until the pointer goes to another one: what it does is on the clip now.
    private var spent: String?

    init(_ s: LibraryState, _ o: OwnPicture) { state = s; own = o }

    private var player: Player { state.model.player }
    private var backdrop: Backdrop { state.own ? own.backdrop : .scene }

    // MARK: The pointer

    func enter(_ c: Card, _ f: CardFace, at x: CGFloat) {
        guard c.id != card?.id || f !== face else { move(to: x); return }
        leave()
        guard c.id != spent else { return }
        spent = nil
        start(c, state.item(c), f, x)
    }

    private func start(_ c: Card, _ i: LibraryItem, _ f: CardFace, _ x: CGFloat, still: Bool = false) {
        turn += 1
        card = c; item = i; face = f; self.x = x
        manner = CardManner.of(i)
        if still { if case .plays = manner {} else { manner = .stands } }
        switch manner {
        case .plays:
            began = CACurrentMediaTime()
            let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            RunLoop.main.add(t, forMode: .common)
            clock = t
        case .compares: before()
        case .sweeps, .stands: draw()
        }
        seen = false
        // (The eye is about the viewer. A sound is only heard while it plays, and then it's what somebody waits for.)
        if state.trying || i.isHeard { tryOut(in: 0.25) }
    }

    private func tryOut(in seconds: Double) {
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.tryOut() } }
        trial = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    func move(to x: CGFloat) {
        guard card != nil, x != self.x else { return }
        self.x = x
        switch manner {
        case .plays, .stands: break
        case .compares: if plain != nil { face?.compare(plain, x) }
        case .sweeps: draw()
        }
    }

    func leave() {
        guard card != nil else { return }
        turn += 1
        clock?.invalidate(); clock = nil
        trial?.cancel(); trial = nil
        face?.rest()
        card = nil; item = nil; face = nil; plain = nil; again = false
        endTrial()
    }

    /// The card was used.
    func spend() {
        spent = card?.id
        leave()
    }

    /// Shows a card with one of its presets, while the pointer is on the preset's chip.
    func show(_ c: Card, _ i: LibraryItem, _ f: CardFace) {
        leave()
        start(c, i, f, 0, still: true)
    }

    // MARK: On the card

    private func tick() {
        // (A window that is hidden under the pointer doesn't always hear that it left.)
        guard state.model.seen else { return leave() }
        // While something plays the viewer gets the machine.
        guard !player.playing else { began = CACurrentMediaTime(); face?.move(nil); return }
        draw()
    }

    /// Draws the next picture for the card, one at a time.
    private func draw() {
        guard let item, !drawing else { again = true; return }
        let turn = turn, painter = painter, b = backdrop, x = Double(x)
        // Only what plays goes on in time: the rest stays at the moment of its still.
        let setting: ParamSpec?, t: Double, stands: Bool
        switch manner {
        case .plays: (setting, t, stands) = (nil, CACurrentMediaTime() - began, false)
        case .sweeps(let p): (setting, t, stands) = (p, 0, false)
        case .compares: (setting, t, stands) = (nil, 0, false)
        case .stands: (setting, t, stands) = (nil, 0, true)
        }
        drawing = true
        again = false
        // (The painter is only touched here, on its queue.)
        queue.async {
            var over: [String: Value] = [:], words: String?
            if let p = setting, let (def, values) = try? painter.settings(item) {
                let v = Value.number(def.swept(p, x, from: (values[p.id] ?? p.def).number))
                over[p.id] = v
                words = "\(p.name) \(p.describe(v))"
            }
            let i = autoreleasepool { try? stands ? painter.still(item, on: b) : painter.frame(item, on: b, at: t, over: over) }, note = words
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                self.drawing = false
                guard self.turn == turn else { if self.again { self.draw() }; return }
                if let i { self.face?.move(i); self.face?.note(note); self.seen = true }
                if self.again, self.clock == nil { self.draw() }
            } }
        }
    }

    private func before() {
        guard let item else { return }
        let turn = turn, painter = painter, b = backdrop
        queue.async {
            let pair = autoreleasepool { try? (without: painter.without(item, on: b), with: painter.frame(item, on: b, at: 0)) }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                guard let self, self.turn == turn, case .compares = self.manner, let pair else { return }
                self.seen = true
                self.plain = pair.without
                self.face?.move(pair.with)
                self.face?.compare(pair.without, self.x)
            } }
        }
    }

    // MARK: On the clip

    /// Shows in the viewer what using the card would do. A sound effect is heard, as soon as the clip plays.
    private func tryOut() {
        guard let item, card != nil else { return }
        // Playback mustn't wait for a shader.
        if player.playing, !seen, !item.isHeard { tryOut(in: 0.1); return }
        let m = state.model
        switch item {
        case .effect, .stack, .look:
            var clips = m.aimed.filter { (item.isHeard ? m.hasSound($0) : $0.kind.isVisual && $0.kind != .null) && !m.isLocked($0) }
            if case .look = item { clips = AppModel.graded(clips) }
            let ids = Set(clips.map(\.id)), made = CardTrial.effects(item)
            guard !ids.isEmpty, !made.isEmpty else { return }
            trying = true
            // Presets of an effect that was just added are tried on that one, not on top of it.
            let there = state.fresh(item.key)
            player.tryOut { c in
                if let there {
                    for x in there { if let i = c.index(x.clip), let j = c.clips[i].effects.firstIndex(where: { $0.id == x.effect }) { c.clips[i].effects[j].params = made[0].params } }
                    return
                }
                for i in c.clips.indices where ids.contains(c.clips[i].id) {
                    // A look takes the place of the one the clip has.
                    if case .look = item, let j = c.clips[i].effects.firstIndex(where: { $0.type == ChimeraFX.effect }) {
                        c.clips[i].effects[j].params["look"] = made[0].params["look"]
                        c.clips[i].effects[j].enabled = true
                    } else { c.clips[i].add(made) }
                }
            }
            if !item.isHeard { run(clips) }
        case .motion, .transition, .title: play(item)
        case .generator, .element, .media: break
        }
    }

    /// Things that take time run in the viewer, where they would be: over the start of the clip, across the cut.
    private func play(_ item: LibraryItem) {
        guard let run = CardTrial.Run(item, state) else { return }
        trying = true
        roll(run.length) { run.show($0, $1) }
    }

    /// An effect that moves is shown moving: the clip goes on from the playhead, over and over. One that the playhead isn't on shows itself, too.
    private func run(_ clips: [Clip]) {
        let c = state.model.comp, now = player.time
        guard let k = clips.first(where: { $0.contains(now) }) ?? clips.first else { return }
        let here = k.contains(now) ? now : c.snapToFrame(k.showing)
        guard case .plays = manner, k.duration > 0.5 else { if here != now { player.peek(here) }; return }
        let from = min(here, max(k.start, k.end - 2))
        roll(min(4, k.end - from) - c.frame) { $0.peek(from + min($1, k.end - from - c.frame)) }
    }

    private func roll(_ length: Double, _ show: @escaping @MainActor (Player, Double) -> Void) {
        let start = CACurrentMediaTime(), rate = state.model.comp.rate
        var last = 0
        show(player, 0)
        // Every picture of the composition once: how smooth it is belongs to what somebody wants to see.
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated {
            guard let self, self.trying, !self.player.playing else { return }
            let n = rate.nearestFrame((CACurrentMediaTime() - start).truncatingRemainder(dividingBy: length + 0.4))
            guard n != last else { return }
            last = n
            show(self.player, rate.time(ofFrame: n))
        } }
        RunLoop.main.add(t, forMode: .common)
        film = t
    }
    private var film: Timer?

    private func endTrial() {
        film?.invalidate(); film = nil
        guard trying else { return }
        trying = false
        player.peek(nil)
        player.tryOut(nil)
    }
}

/// What using something would do to the composition, without doing it.
@MainActor
enum CardTrial {
    /// The effects an item puts on a clip.
    static func effects(_ item: LibraryItem) -> [Effect] {
        func made(_ type: String, _ v: [String: Value], _ n: Int = 0) -> Effect { Effect(id: "try\(n)", type: type, params: v.mapValues { Prop($0) }) }
        switch item {
        case .effect(let id, let preset): return [made(id, item.presets.first { $0.id == preset || $0.name == preset }?.values ?? [:])]
        case .stack(let id): return PresetRegistry.shared.stacks.first { $0.id == id }?.effects.enumerated().map { made($1.type, $1.params, $0) } ?? []
        case .look(let id): return LookStore.shared.find(id).map { [made(ChimeraFX.effect, ["look": .text($0.json)])] } ?? []
        default: return []
        }
    }

    /// Something that takes time: `show` puts one moment of it on the viewer.
    @MainActor
    struct Run {
        let length: Double
        let show: @MainActor (Player, Double) -> Void

        init?(_ item: LibraryItem, _ s: LibraryState) {
            let m = s.model, c = m.comp
            switch item {
            case .motion(let id):
                guard let p = PresetRegistry.shared.motions.first(where: { $0.id == id }), let k = m.aimed.first(where: { p.kinds.contains($0.kind) && !m.isLocked($0) }) else { return nil }
                let e = m.evaluator, now = m.player.time, at = (now - k.start).clamped(0, k.duration), size = Stage.size(k, e, at: at) ?? c.size, pace = s.pace(p), d = min(pace.duration, k.duration)
                m.player.tryOut { c in if let i = c.index(k.id) { p.apply(&c.clips[i], .init(comp: c, size: size, duration: d, amount: pace.amount, at: at)) } }
                let from: Double
                switch p.group {
                case .leave: from = max(k.start, k.end - d - 0.3)
                case .emphasis: from = max(k.start, now - 0.2)
                default: from = k.start
                }
                length = max(0.3, min(k.end - from, p.group == .enter || p.group == .leave || p.group == .emphasis ? d + 0.5 : 6) - c.frame)
                show = { $0.peek(from + $1) }
            case .transition(let id, let preset):
                guard let def = EffectRegistry.shared[id], let r = m.transitionPlaces.first, let k = c.clip(r.clip), !m.isLocked(k) else { return nil }
                let t = Timeline.newTransition(id, on: k, atStart: r.atStart, params: def.presets.first { $0.id == preset }?.values.mapValues { Prop($0) } ?? [:], in: c), d = t.duration
                let cut = r.atStart ? k.start : k.end, from = max(0, cut - d / 2 - 0.35), to = min(cut + d / 2 + 0.35, c.duration - c.frame)
                guard to > from else { return nil }
                m.player.tryOut { c in if let i = c.index(r.clip) { if r.atStart { c.clips[i].transitionIn = t } else { c.clips[i].transitionOut = t } } }
                length = to - from
                show = { $0.peek(from + $1) }
            case .title(let id):
                guard let t = PresetRegistry.shared.titles.first(where: { $0.id == id }) else { return nil }
                // The playhead stays where it is and the title moves through it.
                let now = m.player.time, made = t.build(t.fields.map(\.example), .init(comp: c, start: 0, duration: t.duration)), top = (c.clips.map(\.lane).max() ?? 0) + 1
                length = t.duration
                show = { player, at in
                    player.tryOut { c in
                        c.clips += made.map { k in
                            var x = k
                            x.id = "try" + k.id; x.start += now - at; x.lane += top
                            x.parent = k.parent.map { "try" + $0 }
                            x.matte?.clip = "try" + (k.matte?.clip ?? "")
                            return x
                        }
                    }
                }
            default: return nil
            }
        }
    }
}
