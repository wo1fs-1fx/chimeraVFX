import CoreVideo
import EditCore
import Foundation
import QuartzCore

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
    let seed: Int
    private let make: (Footage, ID, Bool) -> Decoder
    private let store = FrameStore.shared
    private var id = 0

    // Only with the store's lock held:
    private(set) var decoders: [Decoder] = []
    /// Samples that can't be decoded.
    private var broken: Set<Int> = []
    /// Samples the file calls starting points, but aren't, and samples nothing is made from although the file doesn't say so.
    var falseStarts: Set<Int> = [], foundSpare: Set<Int> = []
    /// Nobody can decode it before this time: for ever when it is of a kind macOS can't decode, or was closed.
    private var hopelessUntil = 0.0
    /// How long to leave it alone the next time nothing works.
    private var pause = 10.0
    /// Since when a decoder has been saying that it can't be decoded.
    private var doubted: Double?
    private var hasEnded = false
    /// Seconds without any answer after which a decoder counts as stuck. The ones that replace it get twice as long each time.
    var silence = 4.0
    /// How often in a row the video hardware was tried again in vain.
    private var trials = 0
    /// Colors as the decoder reports them, for files that don't say.
    private var found: ColorInfo?
    private var used = CACurrentMediaTime()
    /// What clips showed of it in single pictures: which first, while which of them, and how far from there the others were that effects asked for, as
    /// many show earlier moments, too. Now and the time before: the next picture of the same clip will need as many.
    private struct Look { var turn: Int, first: Int, far = 0, before = 0 }
    private var looks: [ID: Look] = [:]
    /// How many pictures the effects of a clip that is exported need at a time: at most, and now, from the one that leads to the oldest.
    private struct Recall { var most = 0, lead = -1, oldest = -1; var now: Int { abs(lead - oldest) } }
    private var recalls: [ID: Recall] = [:]
    /// The right picture, when another was given instead while scrubbing, and who wants to know when it is there.
    private var owed: (picture: Int, tell: @Sendable () -> Void)?

    convenience init(_ file: VideoFile, seed: Int) {
        self.init(table: file.table, colors: file.colors, turns: file.turns, mirrored: file.mirrored, hasAlpha: file.hasAlpha, file: file, seed: seed) { VideoDecoder($0, viewer: $1, file: file, isSafe: $2 && file.needsNoHardware) }
    }

    init(table: FrameTable, colors: ColorInfo?, turns: Int = 0, mirrored: Bool = false, hasAlpha: Bool, file: VideoFile? = nil, seed: Int, _ make: @escaping (Footage, ID, Bool) -> Decoder) {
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
        hopelessUntil = .infinity
        hasEnded = true
        store.leave(id)
        store.lock.broadcast()
        store.lock.unlock()
    }

    // MARK: Asking for pictures

    /// The picture on screen at a time. Waits until it is decoded; nil when it can't be.
    /// - Parameters:
    ///   - tell: given while scrubbing. A picture near the right one is fine then, and this is called when the right one has come.
    ///   - patience: how many seconds to wait at most, even when the decoder is still busy.
    ///   - single: only this one is wanted, and nothing that follows it.
    func frame(at time: Double, viewer: ID, tell: (@Sendable () -> Void)? = nil, patience: Double = .infinity, single: Bool = false) -> SourceFrame? {
        store.lock.lock()
        let wanted = table.picture(at: time), began = CACurrentMediaTime()
        used = began
        var decoder = attend(wanted, viewer, hurry: tell != nil, single: single)
        // Worth a moment's wait when only a few pictures have to be decoded for it.
        let close = (decoder?.samples(before: wanted) ?? 0) <= 8
        var picture = wanted, news = began, arrivals = decoder?.arrivals ?? 0, isStandIn = false
        var result: DecodedFrame?
        while case let now = CACurrentMediaTime(), now >= hopelessUntil, now - began < patience {
            guard let good = intact(wanted) else { break }
            picture = good
            if let f = store[id, Int(table.samples[picture])] { f.turn = store.turn; result = f; break }
            if decoder?.closed != false { decoder = attend(picture, viewer, hurry: true, single: single) }
            guard let decoder else { break }
            let late = now - began
            if let tell {
                let reach = late < 0.015 && close ? 0 : late < 0.03 ? 0.25 : late < 0.25 ? 1.5 : .infinity
                if let n = nearest(picture, within: reach) { owed = (picture, tell); picture = n.picture; result = n.frame; isStandIn = true; break }
            }
            decoder.ask(picture)
            // Many pictures may have to be decoded for one, but something should arrive now and then. The video hardware of the whole Mac
            // can get stuck for a minute, when some other program feeds it something odd or a great deal at once.
            if decoder.arrivals != arrivals { arrivals = decoder.arrivals; news = now }
            if now - news > silence * Double(1 << decoder.tries) { replace(decoder); news = now }
            store.lock.wait(until: Date(timeIntervalSinceNow: tell == nil ? min(0.5, silence) : 0.005))
        }
        decoder?.forget(wanted, picture)
        let c = colors ?? found
        store.lock.unlock()
        var f = result.flatMap { source($0, picture, c) }
        f?.isStandIn = isStandIn
        return f
    }

    /// The same picture if it is here already. Doesn't wait and tells no decoder.
    func ready(at time: Double) -> SourceFrame? {
        store.lock.lock()
        let picture = intact(table.picture(at: time)), frame = picture.flatMap { store[id, Int(table.samples[$0])] }, c = colors ?? found
        store.lock.unlock()
        guard let picture, let frame else { return nil }
        return source(frame, picture, c)
    }

    private func source(_ d: DecodedFrame, _ picture: Int, _ c: ColorInfo?) -> SourceFrame? {
        var f = d.source(c ?? .usual(width: d.width, height: d.height), identity: identity(picture))
        f?.turns = turns
        f?.mirrored = mirrored
        f?.hasAlpha = hasAlpha
        f?.place = .init(film: seed, number: picture, count: table.count, rate: table.rate)
        return f
    }

    /// The picture itself unless it is damaged: then the one before it, or the first good one.
    private func intact(_ picture: Int) -> Int? {
        func isBroken(_ p: Int) -> Bool { broken.contains(Int(table.samples[p])) }
        guard isBroken(picture) else { return picture }
        return (0..<picture).last { !isBroken($0) } ?? (picture..<table.count).first { !isBroken($0) }
    }

    /// The same number for the same picture, as long as the file stays as it is.
    func identity(_ picture: Int) -> Int {
        var h = Hasher()
        h.combine(seed); h.combine(table.samples[picture])
        return h.finalize()
    }

    /// Gets ready to show a time soon, and what follows it or, playing backwards, comes before it. Doesn't wait.
    /// - Parameter recall: how many seconds of it effects will need at a time.
    func prepare(_ time: Double, viewer: ID, backward: Bool = false, recall: Double = 0) {
        store.lock.lock(); defer { store.lock.unlock() }
        let p = table.picture(at: time)
        if !decoders.contains(where: { $0.viewer == viewer }) { recalls[viewer] = nil }
        if recall > 0 { recalls[viewer, default: Recall()].most = Int(min(600, recall * table.rate).rounded(.up)) }
        // Somebody else who is about to get there will bring it along.
        if CACurrentMediaTime() < hopelessUntil || decoders.contains(where: { $0.viewer != viewer && $0.covers(p) }) { return }
        used = CACurrentMediaTime()
        if let d = attend(p, viewer, hurry: false), backward { d.turnBack() }
    }

    /// Tells the right decoder what is looked at now. It starts by itself when something is missing.
    @discardableResult
    private func attend(_ picture: Int, _ viewer: ID, hurry: Bool, single: Bool = false) -> Decoder? {
        let now = CACurrentMediaTime()
        guard now >= hopelessUntil else { return nil }
        let mine = decoders.filter { $0.viewer == viewer }
        // One that is close by, or the one of another clip that stands right here: when a clip was cut in two, the second part goes on
        // with the decoder of the first.
        var free = mine.filter { $0.isNear(picture) }.min { abs($0.front - picture) < abs($1.front - picture) }
            ?? decoders.first { (-1...2).contains(picture - $0.front) }
        if free == nil {
            // A jump. Somebody else may be showing the same clip at another time (an export), so busy ones are left alone.
            let idle = decoders.filter { d in
                // Nothing follows a single picture, so its decoder is free as soon as it is there. (Where decoding can only begin here and there it isn't
                // sent back and forth between two clips that show at once. One that shows for the first time goes on with it when it lies ahead: there may be
                // no second time, and each decoder holds up to 200 MB.)
                if single, d.single { return d.asked.isEmpty && (d.viewer == viewer || d.turn != store.turn || table.longestGroup <= 60 || looks[viewer] == nil && d.span == 0 && d.front < picture) }
                if d.viewer == viewer { return hurry || mine.count > 2 || now - d.used > 0.3 }
                // Left over from a clip that is over.
                return d.asked.isEmpty && !d.isAtWork(now)
            }
            free = idle.min { ($0.viewer == viewer ? 0 : 1, $0.used) < ($1.viewer == viewer ? 0 : 1, $1.used) }
        }
        // Who wants a single picture gets it from a decoder that is at work there, too, but doesn't change what that one is up to.
        if single, let free, !free.single, free.viewer != viewer, now - free.used < 1 { return free }
        let d: Decoder
        if let free { d = free } else {
            store.makeRoomForDecoder()
            d = make(self, viewer, now < store.hardwareRests)
            decoders.append(d)
            store.tidyLater()
        }
        d.viewer = viewer
        d.single = single
        d.span = single ? span(picture, viewer) : recalls[viewer].map { max($0.most, $0.now) } ?? 0
        d.turn = store.turn
        d.look(at: picture, now)
        return d.isSafe ? tryHardware(insteadOf: d, picture, now) : d
    }

    /// How far back effects look from what this clip shows first. (More than two seconds, and it is something else that shows the same clip.)
    private func span(_ picture: Int, _ viewer: ID) -> Int {
        var l = looks[viewer] ?? Look(turn: store.turn, first: picture)
        if l.turn != store.turn { l = Look(turn: store.turn, first: picture, before: l.far) }
        if case let far = abs(picture - l.first), Double(far) <= 2 * table.rate { l.far = max(l.far, far) }
        if looks.count > 200 { looks = looks.filter { $0.value.turn > store.turn - 200 } }
        looks[viewer] = l
        return max(l.far, l.before)
    }

    /// The same when it is known beforehand. Who says so first for a picture knows best: then come the effects one by one.
    func expect(from: Double, to: Double, viewer: ID, single: Bool) {
        store.lock.lock(); defer { store.lock.unlock() }
        let p = table.picture(at: to), oldest = table.picture(at: from)
        if single {
            if looks[viewer]?.turn != store.turn { looks[viewer] = Look(turn: store.turn, first: p, far: abs(p - oldest)) }
        } else if case var r = recalls[viewer] ?? Recall(), p == r.lead ? abs(p - oldest) > r.now : !(min(r.lead, r.oldest)...max(r.lead, r.oldest)).contains(p) {
            r.lead = p
            r.oldest = oldest
            recalls[viewer] = r
        }
    }

    /// Without the video hardware, many layers at once can be too much for a busy Mac. So after a while another decoder tries it alongside,
    /// and goes on from here when it keeps up. Nothing is lost when it doesn't.
    private func tryHardware(insteadOf d: Decoder, _ picture: Int, _ now: Double) -> Decoder {
        guard let r = d.rival else {
            // One at a time, and not for ever: it can be this very file that brings the hardware to a halt.
            guard now >= store.nextTrial, trials < 5 else { return d }
            store.nextTrial = now + 2 * silence
            trials += 1
            let r = make(self, d.viewer, false)
            d.rival = r
            r.look(at: picture, now)
            return d
        }
        if r.keepsUp, let i = decoders.firstIndex(where: { $0 === d }) {
            d.rival = nil
            d.close()
            decoders[i] = r
            r.viewer = d.viewer
            r.look(at: picture, now)
            trials = 0
            store.hardwareRests = 0
            store.nextTrial = 0
            return r
        }
        if r.effort > silence { endTrial(d, now) } else { r.look(at: picture, now) }
        return d
    }

    /// It didn't keep up. The next one waits longer each time: 15 seconds, 30, 60, 120.
    private func endTrial(_ d: Decoder, _ now: Double) {
        d.rival?.close()
        d.rival = nil
        store.hardwareRests = now + 60
        store.nextTrial = now + 7.5 * Double(1 << trials)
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
    func took(_ sample: Int, _ frame: DecodedFrame?, _ d: Decoder, keep: Bool = true) {
        if let frame {
            broken.remove(sample)
            doubted = nil
            if hopelessUntil < .infinity { hopelessUntil = 0; pause = 10 }
            if found == nil {
                let tags = CVBufferCopyAttachments(frame.pixels, .shouldPropagate) as? [String: Any] ?? [:]
                found = ColorInfo(tags) ?? .usual(width: frame.width, height: frame.height)
            }
            frame.isSingle = d.single
            // (What only came by goes as soon as the picture is finished.)
            frame.turn = d.asked.contains(Int(table.pictures[sample])) ? store.turn : store.turn - 1
            if keep { store.put(id, sample, frame) }
        } else {
            broken.insert(sample)
            // When the first few all fail, the rest will too.
            if found == nil, broken.count >= min(4, table.count) { giveUp(d) }
        }
        if let o = owed, Int(table.samples[o.picture]) == sample {
            owed = nil
            DispatchQueue.global(qos: .userInteractive).async(execute: o.tell)
        }
    }

    /// A decoder says that macOS can't decode this. It is only believed when another one says so too, a moment later: on a Mac that is short of
    /// memory, or whose video hardware has just broken down, they fail at good pictures as well.
    private func giveUp(_ d: Decoder) {
        let now = CACurrentMediaTime(), since = doubted ?? now
        guard let i = decoders.firstIndex(where: { $0 === d }) else { return }
        if now - since > 0.4 { hopelessUntil = .infinity; return }
        doubted = since
        broken = []
        d.close()
        decoders[i] = make(self, d.viewer, !d.isSafe)
        decoders[i].rest(0.5)
        decoders[i].look(at: max(0, d.front), now)
    }
    var isHopeless: Bool { store.lock.lock(); defer { store.lock.unlock() }; return hopelessUntil == .infinity }
    var isClosed: Bool { store.lock.lock(); defer { store.lock.unlock() }; return hasEnded }

    /// A decoder doesn't answer any more or keeps breaking down. Goes on with another one, by turns with and without the video hardware.
    /// - Parameter hopeless: it will never work.
    func replace(_ d: Decoder, hopeless: Bool = false) {
        let now = CACurrentMediaTime()
        guard let i = decoders.firstIndex(where: { $0 === d }) else {
            if let other = decoders.first(where: { $0.rival === d }) { endTrial(other, now) }
            return
        }
        if hopeless { return giveUp(d) }
        d.close()
        decoders.remove(at: i)
        let tries = d.arrivals > 0 ? 1 : d.tries + 1
        if !d.isSafe { store.hardwareRests = now + 60; store.nextTrial = now + 5 }
        // After a minute it is time to say that it can't be read. Not for ever: it may work again in a while.
        if tries > 3 { hopelessUntil = now + pause; pause = min(600, pause * 6); return }
        let new = make(self, d.viewer, !d.isSafe)
        new.tries = tries
        decoders.append(new)
        new.look(at: max(0, d.front), now)
    }

    /// A decoder sets out for this picture.
    func decodes(_ picture: Int) { store.decodes(id, Int(table.samples[picture])) }

    /// Here, or known to be damaged.
    func isHere(_ picture: Int) -> Bool { let s = Int(table.samples[picture]); return store[id, s] != nil || broken.contains(s) }

    /// Whether the next single picture may show it: often that is only a little later than this one, and effects look back as far.
    func isRecalled(_ sample: Int) -> Bool { let p = Int(table.pictures[sample]); return looks.values.contains { $0.turn == store.turn && abs(p - $0.first) < $0.far } }

    func end(_ d: Decoder) { d.close(); decoders.removeAll { $0 === d }; recalls[d.viewer] = nil }

    /// The memory for what lies between clips that show it at different times: with that, only the first of them has to decode it.
    var between: Int {
        let all = decoders.filter(\.isInStep).sorted { $0.front < $1.front }
        return zip(all, all.dropFirst()).reduce(0) { $0 + $1.0.room(to: $1.1) }
    }

    func wait(for sample: Int, now: Double) -> Double {
        let p = Int(table.pictures[sample])
        return decoders.reduce(now - used + 5) { min($0, $1.asked.contains(p) ? 0 : $1.wait(for: p) + (store.sparing && $1.isAtWork(now) ? 0 : now - $1.used)) }
    }
}
