import EditCore
import Foundation

/// Plays a composition's sound and keeps the time while doing so: `time` is what comes out of the speakers now, and drives the picture.
///
/// A thread of its own mixes about 0.15 seconds ahead (`Score`) onto a `Reel`, from which the sound device takes it (`Speaker`).
/// No call here waits. Sound that isn't decoded yet is silent and comes in as soon as it is there. Without a sound device, and while one
/// is slow to open, a clock takes its place, so the time goes on all the same. It goes on after the end of the composition, too: whoever shows it decides when to stop.
public final class SoundPlayer: @unchecked Sendable {
    private struct Wish { var project: Project; let comp: ID, time: Double, rate: Double, loop: ClosedRange<Double>? }

    private let mixer: Mixer
    let speaker: Speaker
    /// Guards what follows, and wakes the thread.
    private let lock = NSCondition()
    private var isRunning = false, isOn = false
    /// What the thread hasn't seen to yet; always the newest.
    private var wish: Wish?, edit: Project?, grain: Wish?
    /// The time until the first sample comes out.
    private var start = 0.0
    private var reel: Reel?

    // Only for the thread:
    private var score: Score?
    /// Seconds mixed ahead. More when that turns out to be too little.
    private(set) var lead = 0.15
    private var lastGrain: Reel?, idle = 0.0

    public convenience init(mixer: Mixer = Mixer()) { self.init(mixer: mixer, device: SoundDevice.open) }
    /// Without a device it runs by the clock and nothing is heard.
    init(mixer: Mixer, device: ((@escaping SoundDevice.Play, @escaping @Sendable () -> Void) -> SoundDevice?)?) {
        self.mixer = mixer
        speaker = Speaker(device)
        speaker.changed = { [weak self] in self?.wake() }
    }
    deinit { speaker.close() }

    // MARK: For everyone

    /// Starts at `t`. `loop` repeats that part. `rate` 2 is double speed (the pitch stays), -1 is backwards.
    public func play(_ project: Project, comp: ID, from t: Double, rate: Double = 1, loop: ClosedRange<Double>? = nil) {
        let speed = rate.isFinite && rate != 0 ? min(16, max(0.1, abs(rate))) * (rate < 0 ? -1 : 1) : 1
        var from = t.isFinite ? min(1e6, max(0, t)) : 0, range: ClosedRange<Double>?
        if let l = loop, l.lowerBound.isFinite, l.upperBound.isFinite, l.upperBound < 1e6 {
            // Shorter than 0.05 seconds it would only be a buzz.
            let a = max(0, l.lowerBound), b = max(l.upperBound, a + 0.05 * abs(speed)), edge = 0.01 * abs(speed)
            range = a...b
            // Behind the part it would never come back to it.
            if speed > 0, from > b - edge { from = a } else if speed < 0, from < a + edge { from = b }
        }
        lock.lock()
        wish = Wish(project: project, comp: comp, time: from, rate: speed, loop: range)
        edit = nil; grain = nil; reel = nil
        start = from
        isOn = true
        // What plays now goes on until the new sound is ready, but not for long.
        speaker.leave(after: 0.12)
        lock.unlock()
        wake()
    }

    public func stop() {
        lock.lock()
        wish = nil; edit = nil; grain = nil; reel = nil
        isOn = false
        speaker.play(nil)
        lock.unlock()
        wake()
    }

    /// Goes on with an edited project, without a gap. The edit is heard about 0.2 seconds later.
    public func update(_ project: Project) {
        lock.lock()
        let isPlaying = isOn
        if wish != nil { wish?.project = project } else if isOn { edit = project }
        lock.unlock()
        if isPlaying { wake() }
    }

    /// Plays a very short piece at `t`, for dragging the playhead. Of many calls in a row only the newest counts. Does nothing while playing.
    public func scrub(_ project: Project, comp: ID, at t: Double) {
        guard t.isFinite else { return }
        lock.lock()
        let isFree = !isOn
        if isFree { grain = Wish(project: project, comp: comp, time: min(1e6, max(0, t)), rate: 1, loop: nil) }
        lock.unlock()
        if isFree { wake() }
    }

    public var isPlaying: Bool { lock.lock(); defer { lock.unlock() }; return isOn }

    /// The moment that is coming out of the speakers now; nil when it doesn't play.
    public var time: Double? {
        lock.lock()
        let isPlaying = isOn, reel = reel, start = start
        lock.unlock()
        return isPlaying ? reel?.time(at: Speaker.now - speaker.latency) ?? start : nil
    }

    /// Peak levels of the last moment, 0…1 and above when it clips. The volume doesn't change them.
    public var levels: (left: Float, right: Float) {
        lock.lock()
        let reel = reel
        lock.unlock()
        return reel?.levels(at: Speaker.now - speaker.latency) ?? (0, 0)
    }

    /// Of the speakers only, 0…1.
    public var volume: Float {
        get { speaker.volume }
        set { speaker.volume = newValue.isFinite ? min(1, max(0, newValue)) : 1 }
    }

    // MARK: The thread

    private func wake() {
        lock.lock(); defer { lock.unlock() }
        if isRunning { lock.signal(); return }
        guard wish != nil || grain != nil else { return }
        isRunning = true
        let t = Thread { [weak self] in while autoreleasepool(invoking: { self?.turn() ?? false }) {} }
        t.name = "chimeraEDIT sound"
        t.qualityOfService = .userInteractive
        t.start()
    }

    /// One round of the thread. False when there is nothing left to do.
    private func turn() -> Bool {
        lock.lock()
        let isPlaying = isOn, new = wish
        var edited: Project?
        if new == nil, let s = score, !s.isChanging { edited = edit; edit = nil }
        wish = nil
        lock.unlock()

        if !isPlaying { score = nil }
        if let new { begin(new) }
        if let s = score {
            if s.reel.ranShort() { lead = min(0.7, lead * 1.6) }
            while s.reel.waiting < Int(lead * Mixer.rate) { s.make() }
            if let edited { s.change(to: mixer.pool.plan(edited, s.comp)) }
        } else if !isPlaying { scrub() }
        speaker.tend(isBusy: isPlaying || lastGrain != nil)

        lock.lock(); defer { lock.unlock() }
        let isBusy = isOn || grain != nil || lastGrain != nil
        if isBusy { idle = Speaker.now } else if Speaker.now - idle > 8 {
            // The device stays open for a while, so that the next start is quick.
            speaker.close()
            isRunning = false
            return false
        }
        if wish == nil { lock.wait(until: Date(timeIntervalSinceNow: isBusy ? 0.012 : 0.25)) }
        return true
    }

    private func begin(_ w: Wish) {
        let pool = mixer.pool
        let ready = Later { [weak self] in
            let plan = pool.plan(w.project, w.comp), end = Speaker.now + 0.15
            while true {
                let s = Score(plan, w.comp, from: w.time, rate: w.rate, loop: w.loop, pool)
                var whole = true
                for _ in 0..<4 where !s.make() { whole = false }
                // What isn't decoded yet is there in a moment, now that it was asked for. That is worth a short wait.
                if whole || Speaker.now > end || self?.isWanted(w) != true { return s }
                usleep(10_000)
            }
        }
        // Most devices are there in 0.03 seconds. Wireless headphones that sleep take longer, and a start a little later is better than one
        // without its first beat.
        let moment = Speaker.now + 0.3
        speaker.open()
        let s = ready.value
        speaker.wait(until: moment)
        lock.lock(); defer { lock.unlock() }
        // Something else may be wished for by now.
        guard isOn, wish == nil else { return }
        score = s
        reel = s.reel
        speaker.play(s.reel)
    }

    /// Nothing newer has come.
    private func isWanted(_ w: Wish) -> Bool { lock.lock(); defer { lock.unlock() }; return isOn && wish == nil }

    /// Plays 60 milliseconds with soft edges.
    private func scrub() {
        if let r = lastGrain {
            if r.isOver { lastGrain = nil }
            // The one before is heard for a moment, or fast dragging would only be a buzz.
            else if r.heard < 1900 { return }
        }
        lock.lock()
        let wished = grain
        grain = nil
        lock.unlock()
        guard let g = wished, let plan = mixer.pool.plan(g.project, g.comp), !plan.voices.isEmpty else { return }
        speaker.open()
        speaker.wait(until: Speaker.now + 0.12)
        let count = 2880, s = Stereo(count), first = Int((g.time * Mixer.rate).rounded())
        for _ in 0..<5 {
            if MasterSession(plan, at: first, mixer.pool, waits: false).read(count, s.l, s.r) { break }
            usleep(10_000)
        }
        Fader.apply(Fade(from: 0, to: 144, rises: true), 0, count, s.l, s.r)
        Fader.apply(Fade(from: count - 960, to: count, rises: false), 0, count, s.l, s.r)
        let r = Reel(from: g.time, step: 1 / Mixer.rate)
        r.write(s.l, s.r, count, peaks: (s.l.peak(count), s.r.peak(count)))
        r.finish()
        lock.lock(); defer { lock.unlock() }
        guard !isOn else { return }
        lastGrain = r
        speaker.play(r)
    }
}
