import AVFoundation
import CoreAudio
import Foundation
import os

/// Sound on its way to the speakers. One thread puts it on, another takes it off, and it knows which moment of the composition
/// every sample belongs to.
final class Reel: @unchecked Sendable {
    private static let size = 1 << 16, block = 1024

    private let sound = Stereo(Reel.size)
    private let lock = OSAllocatedUnfairLock()
    /// Samples put on and taken off so far. The first is changed by the writer only.
    private var written = 0, taken = 0
    private var isFinished = false, isShort = false
    /// From these samples on the time runs like this: at the start, and after every jump of a loop.
    private var marks: [(sample: Int, time: Double, step: Double)]
    /// The loudest samples in every 1024.
    private var peaks = [(Float, Float)](repeating: (0, 0), count: Reel.size / Reel.block)
    /// A sample and the moment it comes out, by the host's clock.
    private var anchor: (sample: Int, host: Double)?
    private var shown = 0.0

    /// `step` is how much time passes with each sample.
    init(from t: Double, step: Double) { marks = [(0, t, step)] }

    // MARK: The writer

    /// Samples that wait to be heard. Together with new ones they must not be more than 65,536.
    var waiting: Int { lock.lock(); defer { lock.unlock() }; return written - taken }
    /// True once after it ran out of samples.
    func ranShort() -> Bool { lock.lock(); defer { isShort = false; lock.unlock() }; return isShort }

    func write(_ l: Samples, _ r: Samples, _ count: Int, peaks p: (Float, Float)) {
        copy(count, at: written) { i, at, n in
            (sound.l + at).copy(l + i, n)
            (sound.r + at).copy(r + i, n)
        }
        lock.lock(); defer { lock.unlock() }
        for b in (written / Reel.block)...((written + count - 1) / Reel.block) { peaks[b % peaks.count] = p }
        written += count
    }

    /// From the sample `at` on, it is the time `t`.
    func mark(_ at: Int, _ t: Double, _ step: Double) {
        lock.lock(); defer { lock.unlock() }
        while marks.count > 1, Double(marks[1].sample) <= shown { marks.removeFirst() }
        marks.append((at, t, step))
    }

    /// Nothing more comes.
    func finish() { lock.lock(); isFinished = true; lock.unlock() }

    // MARK: The reader

    /// Takes up to `count` samples that are heard from the moment `host` on. What isn't there is silent.
    func take(_ count: Int, _ host: Double, _ l: Samples, _ r: Samples) {
        lock.lock()
        let first = taken, n = min(count, written - taken)
        if n < count && !isFinished { isShort = true }
        if let a = anchor {
            // The times that some devices tell waver a little.
            let expected = a.host + Double(first - a.sample) / Mixer.rate, off = host - expected
            anchor = (first, abs(off) < 0.004 ? expected + off * 0.1 : host)
        } else { anchor = (first, host) }
        lock.unlock()
        copy(n, at: first) { i, at, n in
            (l + i).copy(sound.l + at, n)
            (r + i).copy(sound.r + at, n)
        }
        (l + n).clear(count - n)
        (r + n).clear(count - n)
        lock.lock()
        taken += n
        lock.unlock()
    }

    private func copy(_ count: Int, at first: Int, _ part: (_ from: Int, _ at: Int, _ count: Int) -> Void) {
        let at = first % Reel.size, n = min(count, Reel.size - at)
        part(0, at, n)
        if count > n { part(n, 0, count - n) }
    }

    /// Everything has been taken.
    var isOver: Bool { lock.lock(); defer { lock.unlock() }; return isFinished && taken == written }
    var heard: Int { lock.lock(); defer { lock.unlock() }; return taken }

    // MARK: Everyone

    /// The sample that comes out at a moment of the host's clock. It never goes back. (Lock held.)
    private func sample(at host: Double) -> Double? {
        guard let a = anchor else { return nil }
        shown = max(shown, min(Double(a.sample) + (host - a.host) * Mixer.rate, Double(taken)))
        return shown
    }

    /// The time in the composition of what comes out at a moment of the host's clock. nil before the first sample was taken.
    func time(at host: Double) -> Double? {
        lock.lock(); defer { lock.unlock() }
        guard let x = sample(at: host), let m = marks.last(where: { Double($0.sample) <= x }) ?? marks.first else { return nil }
        return m.time + (x - Double(m.sample)) * m.step
    }

    /// The loudest samples of the last 50 milliseconds.
    func levels(at host: Double) -> (Float, Float) {
        lock.lock(); defer { lock.unlock() }
        guard let x = sample(at: host) else { return (0, 0) }
        let b = Int(x) / Reel.block
        return (max(0, b - 2)...b).reduce((0, 0)) { (max($0.0, peaks[$1 % peaks.count].0), max($0.1, peaks[$1 % peaks.count].1)) }
    }
}

/// Plays reels: to the sound device in use, or, without one, to a clock.
final class Speaker: @unchecked Sendable {
    /// Seconds of the host's clock.
    static var now: Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }

    /// Called when the device needs attention.
    var changed: @Sendable () -> Void = {}
    var useDevice: Bool
    private let desk = Desk()

    // Only for the player's thread:
    private(set) var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    private var device: AudioObjectID?
    private var opened = 0.0, looked = 0.0, failed = -Double.infinity
    /// The moment up to which the clock has taken its samples.
    private var clock: Double?
    private let nowhere = Stereo(Desk.size)

    init(useDevice: Bool) { self.useDevice = useDevice }

    // MARK: For everyone

    /// Plays this one now, and lets go of what plays.
    func play(_ reel: Reel?) { desk.play(reel) }
    /// What plays now goes on for so many seconds, unless something else comes sooner.
    func leave(after seconds: Double) { desk.leave(at: Speaker.now + seconds) }
    var volume: Float { get { desk.volume } set { desk.volume = newValue } }
    /// Seconds from the moment the device takes a sample to the moment it is heard.
    var latency: Double { desk.latency }
    /// For tests: gets what is played, before the volume.
    var listener: (@Sendable (_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ count: Int) -> Void)? {
        get { desk.listener } set { desk.listener = newValue }
    }

    // MARK: For the player's thread

    /// Gets the device ready, which takes about 0.05 seconds the first time.
    func open() {
        // One that has just failed gets half a second to recover.
        guard useDevice, engine == nil, Speaker.now - failed > 0.5 else { return }
        failed = Speaker.now
        guard let used = Speaker.device() else { return }
        let new = AVAudioEngine(), out = new.outputNode.outputFormat(forBus: 0)
        guard out.channelCount > 0, out.sampleRate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: Mixer.rate, channels: 2) else { return }
        let node = AVAudioSourceNode(format: format) { [desk] _, stamp, count, list in
            let sides = UnsafeMutableAudioBufferListPointer(list)
            guard sides.count == 2, let l = sides[0].mData, let r = sides[1].mData else { return noErr }
            desk.play(Int(count), AVAudioTime.seconds(forHostTime: stamp.pointee.mHostTime), l.assumingMemoryBound(to: Float.self), r.assumingMemoryBound(to: Float.self))
            return noErr
        }
        new.attach(node)
        new.connect(node, to: new.mainMixerNode, format: format)
        // The engine stops by itself when the device's format changes. It must not be touched here, on a thread of its own.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: new, queue: nil) { [weak self] _ in
            self?.desk.needsLook = true
            self?.changed()
        }
        new.prepare()
        do { try new.start() } catch {
            stop(new)
            return
        }
        engine = new
        device = used
        opened = Speaker.now
        failed = -.infinity
        desk.latency = min(2, max(0, node.outputPresentationLatency))
        desk.needsLook = false
    }

    /// Called again and again: follows the user to another device, and lets the clock take over while there is none.
    func tend(isBusy: Bool) {
        desk.clean()
        let now = Speaker.now
        if desk.needsLook || now - looked > 0.4 {
            looked = now
            if let e = engine, desk.needsLook || !e.isRunning || Speaker.device() != device || now - max(opened, desk.called) > 0.6 { close() }
            if isBusy { open() }
        }
        guard engine == nil else { clock = nil; return }
        // Like a device, it takes samples a little before they are heard.
        var at = max(clock ?? now, now - 0.25)
        while at < now + 0.02 {
            desk.play(480, at, nowhere.l, nowhere.r)
            at += 0.01
        }
        clock = at
        desk.latency = 0
    }

    func close() {
        if let engine { stop(engine) }
        engine = nil
    }

    private func stop(_ e: AVAudioEngine) {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        e.stop()
    }

    /// The output device the user has chosen.
    private static func device() -> AudioObjectID? {
        var id = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var what = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let answer = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &what, 0, nil, &size, &id)
        return answer == noErr && id != kAudioObjectUnknown ? id : nil
    }
}

/// Where reels are mixed for the device, on its own thread: nothing here may wait or take long.
private final class Desk: @unchecked Sendable {
    static let size = 4096
    private struct Track {
        let reel: Reel
        /// Samples in which it comes in. It goes away in 480.
        let rise: Float
        var gain: Float = 0
        /// When it has to go.
        var until = Double.infinity
    }
    private let lock = OSAllocatedUnfairLock()
    private var tracks: [Track] = []
    /// Reels that are over, for someone with more time to throw away.
    private var done: [Reel] = []
    private var wanted: Float = 1, level: Float = 1
    private var delay = 0.0, last = 0.0, isStale = false
    private var ear: (@Sendable (UnsafePointer<Float>, UnsafePointer<Float>, Int) -> Void)?
    private let part = Stereo(Desk.size)

    init() { tracks.reserveCapacity(16); done.reserveCapacity(64) }

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    var latency: Double { get { locked { delay } } set { locked { delay = newValue } } }
    var needsLook: Bool { get { locked { isStale } } set { locked { isStale = newValue } } }
    var listener: (@Sendable (UnsafePointer<Float>, UnsafePointer<Float>, Int) -> Void)? { get { locked { ear } } set { locked { ear = newValue } } }
    /// When the device asked for sound the last time.
    var called: Double { locked { last } }
    var volume: Float {
        get { locked { wanted } }
        set { locked { wanted = newValue; if tracks.isEmpty { level = newValue } } }
    }

    func play(_ reel: Reel?) {
        locked {
            for i in tracks.indices { tracks[i].until = 0 }
            // As one comes in the other goes, so that they never add up to more than either. Alone it can be quicker and keep its attack.
            if let reel { tracks.append(Track(reel: reel, rise: tracks.isEmpty ? 128 : 480)) }
        }
    }
    func leave(at moment: Double) { locked { for i in tracks.indices { tracks[i].until = min(tracks[i].until, moment) } } }
    func clean() {
        let old = locked { let d = done; done.removeAll(keepingCapacity: true); return d }
        withExtendedLifetime(old) {}
    }

    /// Fills `count` samples that are heard from the moment `host` on.
    func play(_ count: Int, _ host: Double, _ l: Samples, _ r: Samples) {
        l.clear(count); r.clear(count)
        lock.lock(); defer { lock.unlock() }
        last = Speaker.now
        for i in stride(from: 0, to: count, by: Desk.size) {
            let n = min(Desk.size, count - i), at = host + Double(i) / Mixer.rate
            for k in tracks.indices {
                tracks[k].reel.take(n, at, part.l, part.r)
                let isLeaving = tracks[k].until <= at, from = tracks[k].gain, to: Float = isLeaving ? 0 : 1
                let speed = isLeaving ? 480 : tracks[k].rise, m = min(n, Int((abs(to - from) * speed).rounded(.up)))
                let gain = m < n ? to : from + (to - from) * min(1, Float(m) / max(1, abs(to - from) * speed))
                SoundUnit.scale(part.l, part.r, Double(from), Double(gain), m)
                if isLeaving { (part.l + m).clear(n - m); (part.r + m).clear(n - m) }
                (l + i).add(part.l, n)
                (r + i).add(part.r, n)
                tracks[k].gain = gain
            }
            for k in tracks.indices.reversed() where tracks[k].reel.isOver || tracks[k].until <= at && tracks[k].gain == 0 { done.append(tracks.remove(at: k).reel) }
        }
        ear?(l, r, count)
        SoundUnit.scale(l, r, Double(level), Double(wanted), count)
        level = wanted
    }
}
