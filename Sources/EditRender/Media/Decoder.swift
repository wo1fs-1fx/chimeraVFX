import CoreVideo
import EditCore
import Foundation
import QuartzCore

/// A place in a moving picture where decoding goes on, a little ahead of what is on screen. The work happens on its own queue;
/// pictures land in the store. Subclasses know how to decode a sample.
class Decoder: @unchecked Sendable {
    let table: FrameTable
    private weak var footage: Footage?
    private let store = FrameStore.shared
    private let queue = DispatchQueue(label: "chimeraedit.decode", qos: .userInitiated)
    /// How many samples may be on their way at once.
    var most: Int { 1 }
    /// Works without the Mac's video hardware: slower, but it can't get stuck.
    let isSafe: Bool

    // Only with the store's lock held:
    /// Who asks wants single pictures (a poster, a frame for an agent) and not what follows them: nothing is read ahead, and what is only on the way isn't kept.
    var single = false
    /// While which single picture it was asked for something last (see `FrameStore.settle`).
    var turn = 0
    /// How far back what comes by on the way is kept, because effects will ask for it.
    var span = 0 { didSet { if span != oldValue { store.needsChanged() } } }
    /// Where the clip goes that it works for, when that is known.
    var way: Footage.Way?
    /// What its first frame needs, as far as that wasn't decoded yet: effects may look back or ahead right away. It is done in one go, the oldest first.
    var first: ClosedRange<Int>?
    /// How many before it, one after the other, delivered nothing and were replaced by the next.
    var tries = 0
    /// Another one that tries, while this one does without the video hardware, whether that works again.
    var rival: Decoder?
    var viewer: ID
    private(set) var used = 0.0
    /// Which of all looks was its last (see `FrameStore.looked`), and how many pictures it has shown one after the other.
    private var lookNumber = 0, shown = 0
    /// The picture that leads, and which way things go.
    private(set) var front = -1
    private var forward = true
    var isForward: Bool { forward }
    /// The last pictures looked at. Several can belong to one moment, as effects show earlier ones too (echoes): up to nine.
    private var looks: [Int] = []
    /// Moves in a row in one direction: up counts forward, down backward.
    private var trend = 0
    private var stride = 1, lastStep = 1
    /// How many pictures behind the front are still looked at.
    private var trail = 0, lag = 0
    /// Pictures somebody waits for. They come first.
    private(set) var asked: [Int] = []
    /// Counts the samples that came back.
    private(set) var arrivals = 0
    /// Seconds spent on samples before those that are on their way now, and since when those are.
    private var busy = 0.0, busyFrom = 0.0
    private(set) var closed = false
    /// The next sample to decode, and the one decoding began with (-1: not yet), and when that was.
    private var next = 0, origin = -1, began = 0.0
    /// The samples being decoded, each with the one decoding began with, and when that was.
    private var flying: [Int: (origin: Int, began: Double)] = [:]
    /// Counts new beginnings after a breakdown, so that late results from before aren't mistaken for new ones.
    private var run = 0, isFresh = true, troubles = 0, restsUntil = 0.0
    /// How often in a row it has begun again because something was lost, without getting to what it was after.
    private var retries = 0
    /// How many more samples may be decoded before somebody looks at another picture. Ends the work when pictures have to be thrown
    /// away as fast as they come.
    private var fuel = 0
    private var awake = false
    private(set) var frameBytes = 4 << 20 { didSet { if frameBytes != oldValue { store.needsChanged() } } }

    init(_ footage: Footage, viewer: ID, isSafe: Bool = false) {
        self.footage = footage
        table = footage.table
        self.viewer = viewer
        self.isSafe = isSafe
    }

    struct Job {
        let sample: Int
        /// To be handed back with the result.
        let run: Int
        /// Begin with a new decoder.
        let fresh: Bool
        /// It doesn't follow the last one.
        let jump: Bool
        /// Nobody wants to see it: it is only on the way to another.
        let onTheWay: Bool
        /// It is what decoding is after.
        let isGoal: Bool
    }

    /// Decodes a sample and hands the result to `arrived`, now or later. Runs on the queue, without the lock.
    func feed(_ job: Job) { arrived(job, nil) }
    /// Lets go of what decoding needs. Runs on the queue; `feed` can come again after it.
    func reset() {}

    // MARK: What to do (with the lock held)

    /// Within two seconds of what was looked at lately.
    func isNear(_ picture: Int) -> Bool {
        guard let lo = looks.min(), let hi = looks.max() else { return false }
        let far = Int(table.rate * 2) + 1
        return picture > lo - far && picture < hi + far
    }

    /// Somebody looks at this picture now.
    func look(at picture: Int, _ now: Double) {
        // (One more is at work: each gets less.)
        if now - used > 1 { store.needsChanged() }
        used = now
        store.looked += 1
        lookNumber = store.looked
        guard picture != looks.last else { return wake() }
        // What effects look back to is known beforehand in an export. It changes nothing about where things go.
        if !single, span > 0, case let ago = forward ? front - picture : picture - front, ago > 0, ago <= span { lag = max(lag, ago) } else if isNear(picture), let lo = looks.min(), let hi = looks.max() {
            if picture > hi { move(to: picture, by: picture - hi) } else if picture < lo { move(to: picture, by: picture - lo) }
            // Something between those of late: an echo when it is still here, a step back when it isn't.
            else if footage?.isHere(picture) == true { lag = max(lag, abs(front - picture)) } else { looks = []; front = picture }
        } else {
            looks = []
            front = picture
            forward = true
            trend = 0
            stride = 1; lastStep = 1
            trail = 0; lag = 0
            shown = 0
            first = nil
        }
        shown += 1
        looks.append(picture)
        if looks.count > 12 { looks.removeFirst() }
        fuel = single ? 0 : 2 * table.longestGroup + 32
        wake()
    }

    /// From here on it goes backwards.
    func turnBack() { if forward { forward = false; trend = -3; store.needsChanged(); wake() } }

    private func move(to picture: Int, by step: Int) {
        let needed = forward ? 0 : stride
        // (Backwards it needs much more, and at once: what is decoded in one go would be thrown out before it is shown.)
        defer { if (forward ? 0 : stride) != needed { store.needsChanged() } }
        front = picture
        trend = step > 0 ? max(0, trend) + 1 : min(0, trend) - 1
        // One step back is a correction, several are playing backwards.
        let f = trend > 0 || (forward && trend > -3)
        // A single large step is a dropped picture, not a change of speed.
        stride = max(1, min(16, abs(step), lastStep))
        lastStep = abs(step)
        trail = f == forward ? lag : 0
        lag = 0
        forward = f
    }

    func ask(_ picture: Int) { if !asked.contains(picture) { asked.append(picture); wake() } }
    func forget(_ a: Int, _ b: Int) { asked.removeAll { $0 == a || $0 == b } }
    /// Somebody waits for what this sample shows.
    func isAsked(_ sample: Int) -> Bool { asked.contains { Int(table.samples[$0]) == sample } }

    /// The picture that a sample shows here: when it does so several times, the one it gets to next.
    func picture(of sample: Int) -> Int { table.picture(of: sample, from: forward ? front - max(span, trail) : front + max(span, trail), backward: !forward) }

    /// How many pictures to have ready ahead: a quarter of a second, or a whole one when going backwards, as groups are decoded from
    /// their beginning for that. Less when memory is short.
    private var reach: Int {
        let share = Double(store.share(of: self) / frameBytes - span)
        // (In thrift one ahead has to do where there is no room for four: a second would push out what another layer needs.)
        return forward ? Int(max(store.sparing && share < 4 ? 1 : 2, min(16, max(4, table.rate / 4), share / 3))) : Int(max(3, min(120, table.rate, share / 2)))
    }

    /// The memory it needs to get on well, in bytes. Forward that is a handful of pictures. Backwards it is twice the stretch that is decoded in one go, and for
    /// effects a little more than they look back: with less it would have to come from the beginning of each group again and again.
    var room: Int {
        max(80 << 20, forward ? 0 : min(store.most, 2 * Int(min(120, table.rate)) * stride * frameBytes), span == 0 ? 0 : (span + span / 8 + 12) * frameBytes)
    }

    /// It has gone on by the same number of pictures each time. (60 a second in a film of 24 go by two and three in turns.)
    private var isSteady: Bool { looks.count > 3 && zip(looks, looks.dropFirst()).allSatisfy { $1 - $0 == stride } }

    /// Nobody will ask for it: it lies between two of those steps, or behind, or after the end of the clip. (An effect may still want what it looks back or ahead to.)
    private func isPassed(_ picture: Int) -> Bool {
        if asked.contains(picture) { return false }
        if isBeyond(picture) || way != nil && (forward ? front - picture : picture - front) > max(span, trail, 2) { return true }
        return forward && stride > 1 && isSteady && (picture < front || (picture - front) % stride != 0)
    }
    private func isBeyond(_ picture: Int) -> Bool { way.map { ($0.pace < 0 ? $0.last - picture : picture - $0.last) > 2 } ?? false }

    /// It takes its turn with the others: all of them are on screen together.
    private var takesTurns: Bool { store.looked - lookNumber <= 2 * store.decoderCount }

    /// It was used within the last second. In thrift it is at work until the others have had their turn, however long each picture takes: with many layers it would lose what
    /// it needs next to the one that is drawn now, would begin again at the key frame, and all of it would take longer still.
    func isAtWork(_ now: Double) -> Bool { now - used < 1 || store.sparing && takesTurns }

    /// It gets to what this sample shows some time, for another clip than the one that has decoded it.
    func awaits(_ sample: Int) -> Bool {
        let p = picture(of: sample)
        return takesTurns && (forward ? p >= front : way != nil && p <= front) && !isPassed(p)
    }

    /// It is at work side by side with others.
    var isInStep: Bool { !single && takesTurns }
    /// The memory for all that it will show until it is where that one is now, when both go equally fast. None if that is more than a second away and they haven't
    /// been at it for that long: then it is most likely a transition from one place of the film to another, and over before one gets to where the other was.
    func room(to other: Decoder) -> Int {
        let steps = (other.front - front) / stride, second = Int(min(60, table.rate))
        return abs(stride - other.stride) > 1 || steps > second && min(shown, other.shown) <= second ? 0 : steps * frameBytes
    }

    /// True when it gets to this picture soon by itself.
    func covers(_ picture: Int) -> Bool { forward && picture >= front && picture <= front + reach * stride && CACurrentMediaTime() - used < 1 }

    /// Seconds it has been at work in all, waiting for the hardware included.
    var effort: Double { busy + (flying.isEmpty ? 0 : CACurrentMediaTime() - busyFrom) }

    /// Decodes clearly faster than the pictures are shown, and has got as far as what is looked at.
    var keepsUp: Bool {
        guard arrivals >= 12, Double(arrivals) > 1.5 * min(60, table.rate) * effort else { return false }
        return !forward || (front >= 0 && next > Int(table.samples[front]))
    }

    /// Seconds until a picture is likely to be looked at.
    func wait(for picture: Int) -> Double {
        // Effects ask for all that is no further away than `span`, and before long. (Drawing the first of them can take a second.)
        if single { return Double(abs(picture - front)) / max(Double(span), table.rate) }
        let ahead = forward ? picture - front : front - picture
        // A slow clip gets to it late. But for what it has ready, decoding would begin at the key frame again, and most of what others need sooner comes by for them anyway.
        var pace = max(0.1, way?.pace.magnitude ?? 1)
        if pace < 1, ahead >= 0, !forward || ahead <= reach * stride { pace = 1 }
        // What was just shown is needed later than what comes next, if at all. (In thrift what nobody asks for any more makes room for what somebody does.)
        return (store.sparing && isPassed(picture) ? 60 : 0) + Double(ahead >= 0 ? ahead : -ahead <= max(trail, span) ? 1 : -2 * ahead) / table.rate / pace
    }

    /// How many samples have to be decoded before this picture is there.
    func samples(before picture: Int) -> Int {
        let goal = Int(table.samples[picture]), start = start(for: goal)
        return goal - (origin >= 0 && origin <= start && next >= start && next <= goal ? next : start) + flying.count
    }

    private func start(for sample: Int) -> Int { table.start(for: sample, except: footage?.falseStarts ?? []) }

    private func wake() {
        guard !awake, !closed else { return }
        awake = true
        queue.async { [weak self] in self?.work() }
    }

    private func work() {
        while let job = take() {
            if job.fresh { reset() }
            feed(job)
        }
    }

    /// The next thing to do, or nil when there is nothing for now.
    private func take() -> Job? {
        store.lock.lock(); defer { store.lock.unlock() }
        guard !closed, flying.count < most, let goal = goal() else { awake = false; return nil }
        footage?.decodes(goal)
        let rest = restsUntil - CACurrentMediaTime()
        if rest > 0 { queue.asyncAfter(deadline: .now() + rest) { [weak self] in self?.work() }; return nil }
        let s = step(toward: goal)
        if flying.isEmpty { busyFrom = CACurrentMediaTime() }
        flying[s] = (origin, began)
        defer { isFresh = false }
        let isGoal = s == Int(table.samples[goal])
        return Job(sample: s, run: run, fresh: isFresh, jump: s == origin, onTheWay: s != origin && !isGoal && isUnwanted(s, toward: goal), isGoal: isGoal)
    }

    private func isMissing(_ picture: Int) -> Bool { flying[Int(table.samples[picture])] == nil && footage?.isHere(picture) == false }

    /// The picture to work towards: one that somebody waits for, or else the first that is missing from here on.
    private func goal() -> Int? {
        if let all = first {
            if fuel > 0, let p = all.first(where: isMissing) { fuel -= 1; first = p...all.upperBound; return p }
            first = nil
        }
        if let p = asked.first(where: isMissing) { return p }
        guard fuel > 0, front >= 0 else { return nil }
        for k in 0...reach {
            let p = front + (forward ? k : -k) * stride
            // (In thrift not beyond the end of the clip, unless another one goes on there.)
            guard p >= 0, p < table.count, !store.sparing || !isBeyond(p) || footage?.isAwaited(Int(table.samples[p])) == true else { break }
            if isMissing(p) { fuel -= 1; return p }
        }
        return nil
    }

    /// The sample to decode next on the way to a picture: the following one, or a start when that is a shortcut or the picture is behind us.
    private func step(toward picture: Int) -> Int {
        let goal = Int(table.samples[picture])
        var start = start(for: goal)
        // When effects will ask for something before that start, too, it is all done in one go. (What goes on has it already.)
        if span > 0, single, case let oldest = max(0, picture - span), start > Int(table.samples[oldest]), let first = (oldest..<picture).first(where: isMissing) { start = self.start(for: Int(table.samples[first])) }
        if origin < 0 || origin > start || next < start || next > goal { origin = start; next = start; began = CACurrentMediaTime() }
        while next < goal, canSkip(next, toward: picture) { next += 1 }
        defer { next += 1 }
        return next
    }

    private func canSkip(_ s: Int, toward picture: Int) -> Bool {
        // Made from pictures before the one we began with, which aren't there.
        if s != origin, table.stamps[s] < table.stamps[origin] { return true }
        return table.empty.contains(s) || ((table.spare[s] || footage?.foundSpare.contains(s) == true) && isUnwanted(s, toward: picture))
    }

    private func isUnwanted(_ s: Int, toward picture: Int) -> Bool {
        // A few before it come along, for a step back.
        let first = picture - max(span, forward ? (stride > 1 ? 0 : 6) : reach), p = table.picture(of: s, from: first)
        // Any of those on the way can be next while its steps differ. (Nothing comes next after a single picture.)
        if forward, stride > 1, !single, !isSteady { return p < 0 || p < min(front, picture) || footage?.isHere(p) != false }
        return p < 0 || p < first || footage?.isHere(p) != false
    }

    /// Begins later.
    func rest(_ seconds: Double) { restsUntil = CACurrentMediaTime() + seconds }

    func close() {
        closed = true
        asked = []
        rival?.close()
        rival = nil
        queue.async { self.reset() }
    }

    // MARK: Results (from any thread, without the lock)

    /// Takes a decoded picture, or nil when the sample can't be decoded.
    func arrived(_ job: Job, _ image: CVPixelBuffer?) {
        let frame = image.map { DecodedFrame($0) }, sample = job.sample
        store.lock.lock(); defer { store.lock.unlock() }
        guard !closed, job.run == run, let (begin, since) = flying.removeValue(forKey: sample) else { return }
        cameBack()
        if let frame {
            frameBytes = max(1, frame.bytes)
            troubles = 0
            if job.isGoal { retries = 0 }
            // What somebody waits for is kept in any case. (In thrift, of the rest only what will be asked for: the others would push that out.)
            let isIdle = single ? job.onTheWay : store.sparing && isPassed(picture(of: sample)) && footage?.isAwaited(sample) != true
            footage?.took(sample, frame, self, keep: isAsked(sample) || !isIdle)
        } else if retries < 5, footage?.isWorthAnotherTry(sample, since: since) == true {
            retries += 1
            beginAnew()
        } else if begin > 0, sample == begin || footage?.falseStarts.contains(begin) == true {
            isNoStart(begin)
        } else {
            footage?.took(sample, nil, self)
        }
        store.lock.broadcast()
        wake()
    }

    /// Decoding can't begin with this sample: it is made from others.
    func refused(_ job: Job) {
        store.lock.lock(); defer { store.lock.unlock() }
        guard !closed, job.run == run, flying.removeValue(forKey: job.sample) != nil else { return }
        cameBack()
        isNoStart(job.sample)
        store.lock.broadcast()
        wake()
    }

    /// The file says decoding can begin here, but it can't (video with a gradual refresh does that): begin further back.
    private func isNoStart(_ sample: Int) {
        footage?.falseStarts.insert(sample)
        if origin == sample { origin = -1 }
    }

    /// Begins with a new decoder. What is still on its way counts no more: it can be made from what was lost.
    private func beginAnew() {
        run += 1
        isFresh = true
        origin = -1
        flying = [:]
    }

    /// It was on the way to another, and it turned out that nothing is made from it.
    func skipped(_ job: Job) {
        store.lock.lock(); defer { store.lock.unlock() }
        guard job.run == run else { return }
        flying[job.sample] = nil
        cameBack()
        footage?.foundSpare.insert(job.sample)
    }

    /// A sample is done.
    private func cameBack() {
        arrivals += 1
        store.arrivals += 1
        if flying.isEmpty { busy += CACurrentMediaTime() - busyFrom }
    }

    /// The decoder broke down (the Mac slept, the system's decoder crashed), not the picture: begin again with a new one.
    /// - Parameter hopeless: it won't work with a new one either.
    func failed(_ job: Job, hopeless: Bool = false) {
        store.lock.lock(); defer { store.lock.unlock() }
        guard !closed, job.run == run else { return }
        troubles += 1
        if hopeless || troubles > 3 { footage?.replace(self, hopeless: hopeless) } else {
            beginAnew()
            // The first time, the Mac has probably slept. After that, what is missing (memory, a free place in the hardware) needs a moment.
            if troubles + tries > 1 { restsUntil = CACurrentMediaTime() + min(4, 0.5 * Double(troubles << tries)) }
            wake()
        }
        store.lock.broadcast()
    }
}
