import Accelerate
import Foundation
import VFXCore

/// Mixes the sound of a composition: volumes, fades, speed, effects, lanes, nested compositions, transitions.
///
/// - `SoundPlan` works out what is heard, and when: solo and mute, cuts, transitions.
/// - `MasterSession` plays a plan from some moment on: a `MixSession` adds up the clips, a `Limiter` keeps the sum from clipping.
/// - `VoicePlayer` plays one clip: its `ClipReader` follows the source at its speed, `SoundUnit`s are its effects.
/// - Sources are `DecodedSound` (files), `Stretcher` (another speed, same pitch) and `CompSound` (compositions).
///
/// The same stretch always sounds the same, however it is cut into calls. Calls that follow each other are cheapest.
public final class Mixer: SoundSource, SoundMixing, @unchecked Sendable {
    /// Samples per second everywhere in the app.
    public static let rate = 48_000.0

    let pool: SourcePool
    private let lock = NSLock()
    /// Sessions that wait to go on where they stopped.
    private var idle: [MasterSession] = []

    public convenience init() { self.init(store: .shared) }
    init(store: SoundStore) { pool = SourcePool(store) }

    /// `count` pairs of left and right samples from `start` seconds on. Waits for sound that isn't decoded yet. What can't be read is silent.
    public func mix(_ project: Project, comp: ID, from start: Double, count: Int) -> [Float] {
        guard count > 0 else { return [] }
        guard abs(start) < 1e7, let plan = pool.plan(project, comp) else { return [Float](repeating: 0, count: count * 2) }
        let first = Int((start * Mixer.rate).rounded())
        lock.lock()
        let found = idle.firstIndex { $0.plan === plan && $0.position == first }.map { idle.remove(at: $0) }
        lock.unlock()
        let session = found ?? MasterSession(plan, at: first, pool, waits: true)
        let s = Stereo(count)
        _ = session.read(count, s.l, s.r)
        lock.lock()
        idle.append(session)
        if idle.count > 4 { idle.removeFirst() }
        lock.unlock()
        return [Float](unsafeUninitializedCapacity: count * 2) { out, n in
            if let p = out.baseAddress {
                vDSP_mmov(s.l, p, 1, vDSP_Length(count), 1, 2)
                vDSP_mmov(s.r, p + 1, 1, vDSP_Length(count), 1, 2)
            }
            n = count * 2
        }
    }

    /// Files were changed: what was read of them is out of date.
    public func forget() { pool.forget() }

    /// How loud it is around a moment, over about 50 ms: 0 is silence, usual music swings up to 1. The same value each time.
    /// The main thread waits for 0.05 seconds at most and gets 0 for what isn't worked out by then.
    public func loudness(_ project: Project, comp: ID, at t: Double) -> Double {
        guard t.isFinite, let plan = pool.plan(project, comp) else { return 0 }
        return pool.analysis(plan).loudness(at: t)
    }

    /// 64 bands from 40 Hz to 16 kHz, each 0…1, which fall off softly, and 64 samples of the wave (-1…1).
    public func spectrum(_ project: Project, comp: ID, at t: Double) -> (bands: [Float], wave: [Float]) {
        guard t.isFinite, let plan = pool.plan(project, comp) else { return ([Float](repeating: 0, count: 64), [Float](repeating: 0, count: 64)) }
        return pool.analysis(plan).spectrum(at: t)
    }
}
