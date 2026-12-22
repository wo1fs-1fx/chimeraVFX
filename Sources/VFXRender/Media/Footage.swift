import CoreVideo
import Foundation
import QuartzCore
import VFXCore

/// A moving picture that is in use: a video file or an animated image. Finds the picture for a time, and keeps decoders at work on it.
final class Footage: FrameOwner, @unchecked Sendable {
    let table: FrameTable
    let colors: ColorInfo?
    let turns: Int
    let mirrored: Bool
    let hasAlpha: Bool
    /// nil for animated images.
    let file: VideoFile?
    /// Tells its pictures apart from those of other files, and from its own before the file was changed.
    private let seed: Int
    private let make: (Footage, ID) -> Decoder
    private let store = FrameStore.shared
    private var id = 0

    // Only with the store's lock held:
    private(set) var decoders: [Decoder] = []
    /// Samples that can't be decoded.
    private var broken: Set<Int> = []
    /// Samples the file calls starting points, but aren't, and samples nothing is made from although the file doesn't say so.
    var falseStarts: Set<Int> = [], foundSpare: Set<Int> = []
    /// Nothing in it can be decoded, or it was closed.
    private var hopeless = false
    /// Colors as the decoder reports them, for files that don't say.
    private var found: ColorInfo?
    private var used = CACurrentMediaTime()
    /// The right picture, when another was given instead while scrubbing, and who wants to know when it is there.
    private var owed: (picture: Int, tell: @Sendable () -> Void)?

    convenience init(_ file: VideoFile, seed: Int) {
        self.init(table: file.table, colors: file.colors, turns: file.turns, mirrored: file.mirrored, hasAlpha: file.hasAlpha, file: file, seed: seed) { VideoDecoder($0, viewer: $1, file: file) }
    }

    init(table: FrameTable, colors: ColorInfo?, turns: Int = 0, mirrored: Bool = false, hasAlpha: Bool, file: VideoFile? = nil, seed: Int, _ make: @escaping (Footage, ID) -> Decoder) {
        self.table = table
        self.colors = colors
        self.turns = turns
        self.mirrored = mirrored
        self.hasAlpha = hasAlpha
        self.file = file
        self.seed = seed
        self.make = make
        store.lock.lock()
        id = store.join(self)
        store.lock.unlock()
    }

    deinit {
        // Not here: whoever lets go of it last may be holding the lock.
        let store = store, id = id, decoders = decoders
        DispatchQueue.global(qos: .utility).async {
            store.lock.lock()
            for d in decoders { d.close() }
            store.leave(id)
            store.lock.unlock()
        }
    }

    /// The file is gone or was replaced: nobody gets pictures from here any more.
    func close() {
        store.lock.lock()
        for d in decoders { d.close() }
        decoders = []
        hopeless = true
        store.leave(id)
        store.lock.broadcast()
        store.lock.unlock()
    }

    // MARK: Asking for pictures

    /// The picture on screen at a time. Waits until it is decoded; nil when it can't be.
    /// - Parameter tell: given while scrubbing. A picture near the right one is fine then, and this is called when the right one has come.
    func frame(at time: Double, viewer: ID, tell: (@Sendable () -> Void)? = nil) -> SourceFrame? {
        store.lock.lock()
        let wanted = table.picture(at: time), began = CACurrentMediaTime()
        used = began
        let decoder = attend(wanted, viewer, hurry: tell != nil)
        // Worth a moment's wait when only a few pictures have to be decoded for it.
        let close = (decoder?.samples(before: wanted) ?? 0) <= 8
        var picture = wanted, news = began, arrivals = decoder?.arrivals ?? 0, restarted = false
        var result: DecodedFrame?
        while !hopeless {
            // A damaged picture is replaced by the one before it, or the first good one.
            while picture > 0, broken.contains(Int(table.samples[picture])) { picture -= 1 }
            let sample = Int(table.samples[picture])
            if let f = store[id, sample] { result = f; break }
            if broken.contains(sample) {
                guard let n = nearest(wanted, within: .infinity) else { break }
                picture = n.picture; result = n.frame
                break
            }
            guard let decoder, !decoder.closed else { break }
            let now = CACurrentMediaTime(), late = now - began
            if let tell {
                let reach = late < 0.015 && close ? 0 : late < 0.03 ? 0.25 : late < 0.25 ? 1.5 : .infinity
                if let n = nearest(picture, within: reach) { owed = (picture, tell); picture = n.picture; result = n.frame; break }
            }
            decoder.ask(picture)
            // Many pictures may have to be decoded for one, but something should arrive now and then.
            if decoder.arrivals != arrivals { arrivals = decoder.arrivals; news = now }
            if now - news > 5 {
                if restarted { break }
                restarted = true; news = now
                decoder.restart()
            }
            store.lock.wait(until: Date(timeIntervalSinceNow: tell == nil ? 1 : 0.005))
        }
        decoder?.forget(wanted, picture)
        let c = colors ?? found ?? .usual(width: result?.width ?? 0, height: result?.height ?? 0)
        store.lock.unlock()

        guard var f = result?.source(c, identity: identity(picture)) else { return nil }
        f.turns = turns
        f.mirrored = mirrored
        f.hasAlpha = hasAlpha
        return f
    }

    /// The same number for the same picture, as long as the file stays as it is.
    func identity(_ picture: Int) -> Int {
        var h = Hasher()
        h.combine(seed); h.combine(table.samples[picture])
        return h.finalize()
    }

    /// Gets ready to show a time soon, without waiting.
    func prepare(_ time: Double, viewer: ID) {
        store.lock.lock(); defer { store.lock.unlock() }
        let p = table.picture(at: time)
        // Somebody who is about to get there will bring it along.
        if hopeless || decoders.contains(where: { $0.covers(p) }) { return }
        used = CACurrentMediaTime()
        attend(p, viewer, hurry: false)
    }

    /// Tells the right decoder what is looked at now. It starts by itself when something is missing.
    @discardableResult
    private func attend(_ picture: Int, _ viewer: ID, hurry: Bool) -> Decoder? {
        guard !hopeless else { return nil }
        let now = CACurrentMediaTime()
        let mine = decoders.filter { $0.viewer == viewer }
        // One that is close by, or the one of another clip that stands right here: when a clip was cut in two, the second part goes on
        // with the decoder of the first.
        let near = mine.filter { $0.isNear(picture) }.min { abs($0.front - picture) < abs($1.front - picture) }
        // Otherwise it is a jump. Somebody else may be showing the same clip at another time (an export), so busy ones are left alone.
        let free = near ?? decoders.first { (-1...2).contains(picture - $0.front) }
            ?? mine.filter { hurry || now - $0.used > 0.3 }.min { $0.used < $1.used }
            ?? (mine.count >= 3 ? mine.min { $0.used < $1.used } : nil)
        let d: Decoder
        if let free { d = free } else {
            store.makeRoomForDecoder()
            d = make(self, viewer)
            decoders.append(d)
            store.tidyLater()
        }
        d.viewer = viewer
        d.look(at: picture, now)
        return d
    }

    /// The decoded picture closest to another one, at most some seconds away.
    private func nearest(_ picture: Int, within seconds: Double) -> (picture: Int, frame: DecodedFrame)? {
        guard seconds > 0 else { return nil }
        let t = table.times[picture]
        var best: (picture: Int, frame: DecodedFrame, off: Double)?
        for (sample, f) in store.all(of: id) {
            let p = Int(table.pictures[sample])
            guard p >= 0 else { continue }
            let off = abs(table.times[p] - t)
            if off <= seconds, off < best?.off ?? .infinity { best = (p, f, off) }
        }
        return best.map { ($0.picture, $0.frame) }
    }

    // MARK: From decoders (with the lock held)

    /// A picture was decoded, or can't be.
    func took(_ sample: Int, _ frame: DecodedFrame?) {
        if let frame {
            broken.remove(sample)
            if found == nil {
                let tags = CVBufferCopyAttachments(frame.pixels, .shouldPropagate) as? [String: Any] ?? [:]
                found = ColorInfo(tags) ?? .usual(width: frame.width, height: frame.height)
            }
            store.put(id, sample, frame)
        } else {
            broken.insert(sample)
            // When the first few all fail, the rest will too.
            if found == nil, broken.count >= min(4, table.count) { hopeless = true }
        }
        if let o = owed, Int(table.samples[o.picture]) == sample {
            owed = nil
            DispatchQueue.global(qos: .userInteractive).async(execute: o.tell)
        }
    }

    func giveUp() { hopeless = true }

    /// Here, or known to be damaged.
    func isHere(_ picture: Int) -> Bool { let s = Int(table.samples[picture]); return store[id, s] != nil || broken.contains(s) }

    func end(_ d: Decoder) { d.close(); decoders.removeAll { $0 === d } }

    func wait(for sample: Int, now: Double) -> Double {
        let p = Int(table.pictures[sample])
        return decoders.reduce(now - used + 5) { min($0, $1.asked.contains(p) ? 0 : $1.wait(for: p) + now - $1.used) }
    }
}
