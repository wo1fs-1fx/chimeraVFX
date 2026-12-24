import Accelerate
import EditCore
import Foundation

/// Mixes what a reel plays, from a moment on: at its speed, forwards or backwards, round and round, and with edits on the way.
final class Score {
    /// Samples in one go; samples in which one way through a loop goes over into the next, and one version of the project into another.
    private static let size = 1024, seam = 240, change = 480

    let reel: Reel, comp: ID
    private let rate: Double, loop: ClosedRange<Double>?, pool: SourcePool
    private var plan: SoundPlan?
    /// Samples made so far.
    private var made = 0
    /// The current way through: where on the reel it begins and ends, and its place in the sound at its beginning.
    private var began = 0, ends = Int.max, base = 0
    private var session: MasterSession?, old: MasterSession?, fading = 0
    /// Made in the background: the next way through a loop, and the sound after an edit.
    private var next: Later<MasterSession?>?, coming: Later<MasterSession?>?
    private let sound = Stereo(size), other = Stereo(size)

    init(_ plan: SoundPlan?, _ comp: ID, from t: Double, rate: Double, loop: ClosedRange<Double>?, _ pool: SourcePool) {
        self.plan = plan; self.comp = comp; self.rate = rate; self.loop = loop; self.pool = pool
        reel = Reel(from: t, step: rate / Mixer.rate)
        base = place(t)
        if let l = loop { ends = max(1, place(rate > 0 ? l.upperBound : l.lowerBound) - base) }
        session = Score.session(plan, base, rate, pool)
    }

    /// A moment's place in the sound at this speed. Backwards, places are counted from the end of time, so that they grow as well.
    private func place(_ t: Double) -> Int { Int((t * Mixer.rate / rate).rounded()) }

    private static func session(_ plan: SoundPlan?, _ place: Int, _ rate: Double, _ pool: SourcePool) -> MasterSession? {
        guard let plan, !plan.voices.isEmpty else { return nil }
        if rate == 1 { return MasterSession(plan, at: place, pool, waits: false) }
        let whole = pool.whole(plan, speed: abs(rate), waits: false), size = MixSession.size
        return MasterSession(at: place) { first, l, r in
            if rate > 0 { return whole.read(first, size, l, r, wait: false) }
            let isWhole = whole.read(-first - size, size, l, r, wait: false)
            vDSP_vrvrs(l, 1, vDSP_Length(size))
            vDSP_vrvrs(r, 1, vDSP_Length(size))
            return isWhole
        }
    }

    private func later(_ place: Int) -> Later<MasterSession?> { Later { [plan, rate, pool] in Score.session(plan, place, rate, pool) } }

    /// Goes over into another version of the composition, as soon as that is ready.
    func change(to new: SoundPlan?) {
        guard new !== plan else { return }
        plan = new
        next = nil
        coming = later(base + made - began)
    }
    var isChanging: Bool { coming != nil }

    /// Mixes the next 1024 samples onto the reel. False when something isn't decoded yet and was left silent.
    @discardableResult func make() -> Bool {
        if let c = coming, let new = c.ifReady {
            coming = nil
            old = session
            session = new
            fading = Score.change
            // The sound went on while this was made ready.
            while let s = new, s.position < base + made - began { s.read(min(Score.size, base + made - began - s.position), other.l, other.r) }
        }
        var peaks: (Float, Float) = (0, 0), done = 0, whole = true
        while done < Score.size {
            // Up to the next place where something changes.
            var n = Score.size - done
            let turn = loop == nil ? Int.max : ends - Score.seam
            n = min(n, made < turn ? turn - made : ends - made)
            if fading > 0 { n = min(n, fading) }
            let l = sound.l + done, r = sound.r + done
            if !read(session, n, l, r, &peaks) { whole = false }
            if fading > 0 {
                read(old, n, other.l, other.r, &peaks)
                blend(Score.change - fading, of: Score.change, n, l, r)
                fading -= n
                if fading == 0 { old = nil }
            }
            if let loop {
                let first = rate > 0 ? loop.lowerBound : loop.upperBound, final = rate > 0 ? loop.upperBound : loop.lowerBound
                if next == nil, ends - made < Int(1.5 * Mixer.rate) { next = later(place(first) - Score.seam) }
                if made >= turn {
                    // The new way through comes in before the seam, so that a beat right on it keeps its punch.
                    vDSP_vswap(l, 1, other.l, 1, vDSP_Length(n))
                    vDSP_vswap(r, 1, other.r, 1, vDSP_Length(n))
                    read(next?.value ?? nil, n, l, r, &peaks)
                    blend(made - turn, of: Score.seam, n, l, r)
                }
                if made + n == ends {
                    session = next?.value ?? nil
                    next = nil; coming = nil; old = nil
                    fading = 0
                    began = ends
                    base = place(first)
                    ends = began + max(Score.seam, place(final) - base)
                    reel.mark(began, first, rate / Mixer.rate)
                }
            }
            made += n
            done += n
        }
        reel.write(sound.l, sound.r, Score.size, peaks: peaks)
        return whole
    }

    @discardableResult private func read(_ s: MasterSession?, _ n: Int, _ l: Samples, _ r: Samples, _ peaks: inout (Float, Float)) -> Bool {
        guard let s else { l.clear(n); r.clear(n); return true }
        let whole = s.read(n, l, r), p = s.takePeaks()
        peaks = (max(peaks.0, p.0), max(peaks.1, p.1))
        return whole
    }

    /// `l` and `r` come in and `other` goes away, `at` samples into a crossfade.
    private func blend(_ at: Int, of length: Int, _ n: Int, _ l: Samples, _ r: Samples) {
        let a = Double(at) / Double(length), b = Double(at + n) / Double(length)
        SoundUnit.scale(l, r, a, b, n)
        SoundUnit.add(other.l, to: l, 1 - a, 1 - b, n)
        SoundUnit.add(other.r, to: r, 1 - a, 1 - b, n)
    }
}

/// Something that is worked out in the background.
final class Later<T>: @unchecked Sendable {
    private let lock = NSCondition()
    private var result: T?

    init(_ make: @escaping () -> T) {
        // A queue of its own gets a thread even when all cores are busy with pictures.
        let work = DispatchWorkItem { [self] in
            let r = make()
            lock.lock()
            result = r
            lock.broadcast()
            lock.unlock()
        }
        DispatchQueue(label: "chimeraedit.sound.later", qos: .userInteractive).async(execute: work)
    }

    /// nil when it isn't ready yet.
    var ifReady: T? { lock.lock(); defer { lock.unlock() }; return result }
    /// Waits for it.
    var value: T {
        lock.lock(); defer { lock.unlock() }
        while true {
            if let result { return result }
            lock.wait()
        }
    }
    /// Waits for it up to that moment of the host's clock.
    func value(until end: Double) -> T? {
        lock.lock(); defer { lock.unlock() }
        while result == nil, Speaker.now < end { lock.wait(until: Date(timeIntervalSinceNow: end - Speaker.now)) }
        return result
    }
}
