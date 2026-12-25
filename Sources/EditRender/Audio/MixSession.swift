import Accelerate
import EditCore
import Foundation

/// The sources clips play from, shared by everything that mixes them. Those that wait for decoding and those that don't are kept
/// apart, so that an export never holds up the playback.
final class SourcePool: @unchecked Sendable {
    let store: SoundStore
    private let lock = NSLock()
    private var made: [String: AnyObject] = [:]
    private var order: [String] = []

    init(_ store: SoundStore) { self.store = store }

    /// `make` runs when there is none for the key yet. The ones used last stay.
    func shared<T: AnyObject>(_ key: String, _ make: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        order.removeAll { $0 == key }
        order.append(key)
        if let s = made[key] as? T { return s }
        while order.count > 64 { made[order.removeFirst()] = nil }
        let s = make()
        made[key] = s
        return s
    }

    /// What a voice plays, or nil when its file is missing.
    func reader(for v: Voice, pitch: Double = 1, in plan: SoundPlan, _ evaluator: Evaluator, waits: Bool) -> ClipReader? {
        let c = v.clip, source: SampleSource, key: String
        if c.kind == .comp {
            guard let inner = c.comp.flatMap({ plan.inner[$0] }) else { return nil }
            key = "\(inner.key)|\(waits)"
            source = shared(key) { CompSound(inner, self, waits: waits) }
        } else {
            guard let item = plan.project.item(c.media), let s = try? store.sound(item, project: plan.project.id) else { return nil }
            if !waits { s.goOn() }
            key = "\(s.key)|\(waits)"
            source = s
        }
        return ClipReader(c, source, pitch: pitch, evaluator) { speed in shared("\(key)|\(speed)") { Stretcher(source, SteadyWarp(speed: speed)) } }
    }

    /// A whole composition at another speed with its pitch kept, for playing it.
    func whole(_ plan: SoundPlan, speed: Double, waits: Bool) -> SampleSource {
        let key = "\(plan.key)|\(waits)", source = shared(key) { CompSound(plan, self, waits: waits) }
        return speed == 1 ? source : shared("\(key)|\(speed)") { Stretcher(source, SteadyWarp(speed: speed)) }
    }

    // MARK: Plans

    /// Plans of the compositions and projects seen last. A picture asks for the loudness of every composition in it.
    private var plans: [(project: Project, comp: ID, plan: SoundPlan)] = []

    /// What is heard of a composition. As long as nothing that can be heard changes it is the same object, so that whatever plays it can go on.
    func plan(_ project: Project, _ comp: ID) -> SoundPlan? {
        lock.lock(); defer { lock.unlock() }
        // Comparing is quick: copies of a project share their lists.
        if let i = plans.lastIndex(where: { $0.comp == comp && $0.project.id == project.id && $0.project.media == project.media && $0.project.comps == project.comps }) {
            if i < plans.count - 1 { plans.append(plans.remove(at: i)) }
            return plans[plans.count - 1].plan
        }
        guard let c = project.comp(comp) else { return nil }
        let before = plans.last { $0.comp == comp && $0.project.id == project.id }?.plan
        let new = SoundPlan(project, c, old: before), plan = before.map { $0.sounds(like: new) ? $0 : new } ?? new
        plans.append((project, comp, plan))
        if plans.count > 32 { plans.removeFirst() }
        return plan
    }

    /// Files were changed: everything is read again.
    func forget() { lock.lock(); (plans, made, order) = ([], [:], []); lock.unlock() }

    func analysis(_ plan: SoundPlan) -> SoundAnalysis { shared("\(plan.key)|analysis") { SoundAnalysis(plan, self) } }

    /// For expressions that move the sound itself: how loud it would be without them.
    func loudness(_ plan: SoundPlan, at t: Double) -> Double {
        analysis(plan.hasExpressions && !plan.isPlain ? shared("\(plan.key)|plain") { SoundPlan(plan.project, plan.comp, isPlain: true) } : plan).loudness(at: t)
    }

    // MARK: Other clips

    /// How loud a voice is, for effects of other clips.
    func envelope(_ v: Voice, in plan: SoundPlan, waits: Bool) -> Envelope {
        shared("\(plan.key)|\(waits)|envelope|\(v.clip.id)") {
            Envelope(v) { [unowned self, unowned plan] v in
                let isLifted = v.clip.effects.contains { $0.type == "voiceBoost" }, level = isLifted ? nil : speech(v, in: plan, waits: waits)
                return (VoicePlayer(v, Evaluator(project: plan.project, comp: plan.comp), plan, self, waits: waits), level.map { (-20 - $0).clamped(-8, 30) } ?? 0)
            }
        }
    }
}

/// A composition as the source of a clip.
final class CompSound: SampleSource {
    private let plan: SoundPlan
    private unowned let pool: SourcePool
    private let pages = PageCache()
    /// Up to three at different places. The one used last is at the end.
    private var sessions: [MixSession] = []

    /// Not up to who reads: one that doesn't wait leaves holes, and would be gone on with by one that does.
    private let waits: Bool

    init(_ plan: SoundPlan, _ pool: SourcePool, waits: Bool) { self.plan = plan; self.pool = pool; self.waits = waits }

    func read(_ from: Int, _ count: Int, _ l: Samples, _ r: Samples, wait: Bool) -> Bool {
        let whole = pages.read(from, count, l, r, wait: wait) { first, out, _ in
            if let i = sessions.firstIndex(where: { $0.position == first }) { sessions.append(sessions.remove(at: i)) } else {
                if sessions.count == 3 { sessions.removeFirst() }
                sessions.append(MixSession(plan, at: first, pool, waits: waits))
            }
            let s = sessions[sessions.count - 1]
            var whole = true
            for i in stride(from: 0, to: PageCache.size, by: MixSession.size) where !s.next(out.l + i, out.r + i) { whole = false }
            return whole
        }
        // One of a fixed length can end in the middle of a sound.
        if let d = plan.comp.fixedDuration {
            let end = Int((d * Mixer.rate).rounded())
            Fader.apply(Fade(from: end - SoundPlan.edge, to: end, rises: false), from, count, l, r)
        }
        return whole
    }
}

/// A composition being mixed from some moment on, block by block. Blocks lie on a fixed grid and settings are read at fixed
/// moments, so the result doesn't depend on how it is asked for.
final class MixSession {
    /// Samples in a block, and between two looks at the settings (5 ms).
    static let size = 1024, step = 256

    let plan: SoundPlan
    /// The sample the next block starts at.
    private(set) var position: Int
    private unowned let pool: SourcePool
    private let waits: Bool
    private let evaluator: Evaluator
    private var active: [VoicePlayer] = []
    private var upcoming: ArraySlice<Voice>
    /// How many mixes in the whole program may work on several clips at once, each with as many threads as there are cores. They can
    /// all have to wait for files to be decoded: with compositions inside compositions they could otherwise take all 64 threads that
    /// the system gives out for such work, and leave none to the decoders.
    private static let wide = DispatchSemaphore(value: max(1, 40 / ProcessInfo.processInfo.activeProcessorCount))

    /// Starts at the block that holds a sample.
    init(_ plan: SoundPlan, at sample: Int, _ pool: SourcePool, waits: Bool) {
        self.plan = plan; self.pool = pool; self.waits = waits
        position = sample.floored(by: MixSession.size) * MixSession.size
        let loudness: @Sendable (Double) -> Double = { [weak pool] t in pool?.loudness(plan, at: t) ?? 0 }
        evaluator = Evaluator(project: plan.project, comp: plan.comp, loudness: plan.hasExpressions && !plan.isPlain ? loudness : nil)
        upcoming = plan.voices[...]
        begin()
    }

    /// Mixes the next block and adds it. False when something in it isn't decoded yet and was left silent.
    func next(_ l: Samples, _ r: Samples) -> Bool {
        begin()
        let at = position, waits = waits
        // Several clips are worked out side by side, and then added up in the same order each time. Expressions stay on this thread,
        // which has a JavaScript context for them.
        let free = active.filter { !$0.hasExpressions }
        if free.count > 2, MixSession.wide.wait(timeout: .now()) == .success {
            DispatchQueue.concurrentPerform(iterations: free.count) { free[$0].render(at, wait: waits) }
            MixSession.wide.signal()
        } else { for v in free { v.render(at, wait: waits) } }
        for v in active where v.hasExpressions { v.render(at, wait: waits) }
        var whole = true
        for v in active where !v.add(at, l, r) { whole = false }
        position += MixSession.size
        active.removeAll { $0.last <= position }
        return whole
    }

    /// Gets the clips ready that are heard soon. Those that are in the middle already get up to speed first.
    private func begin() {
        while let v = upcoming.first, v.first - VoicePlayer.lead < position + MixSession.size {
            upcoming.removeFirst()
            guard v.last + (v.rings && !v.clip.effects.isEmpty ? VoicePlayer.longestTail : 0) > position, let p = VoicePlayer(v, evaluator, plan, pool, waits: waits), p.last > position else { continue }
            p.start(at: position)
            active.append(p)
        }
    }
}
