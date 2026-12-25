import AVFoundation
import EditCore

/// When each picture of a video is on screen, and how it is stored. "Pictures" are counted in the order they are shown and
/// "samples" in the order they are stored and decoded; the two differ when pictures are made from later ones (B-frames).
struct FrameTable: Sendable {
    // For each picture:
    /// The second it appears.
    private(set) var times: [Double] = []
    /// The sample it is stored in.
    private(set) var samples: [Int32] = []
    /// When the last one is over.
    private(set) var end = 0.0

    // For each sample:
    /// Its place in time among the others.
    private(set) var stamps: [Int64] = []
    /// The picture it shows, or -1 when it is never shown.
    private(set) var pictures: [Int32] = []
    /// All pictures it shows, in order, where that is more than one: an edit list can play a stretch several times.
    private(set) var again: [Int: [Int]] = [:]
    /// No other picture is made from it, so it can be left out on the way to a later one.
    private(set) var spare: [Bool] = []
    /// It holds no data: the picture before stays on screen.
    private(set) var empty: Set<Int> = []
    /// The samples decoding can begin at, in order.
    private(set) var starts: [Int32] = [0]
    /// The most samples from one start to the next.
    private(set) var longestGroup = 1

    /// Pictures per second: a standard rate where it is close to one.
    private(set) var rate = 30.0
    /// Every picture lies on the beat of that rate.
    private(set) var steady = false
    /// The file ends before its last pictures, like a download that broke off. Only those that are there count.
    private(set) var isCut = false
    /// A picture counts as shown this much before its time, because times in projects are rounded too.
    private(set) var tolerance = 1e-5

    var count: Int { times.count }

    /// A stretch of the stored video that is shown. Phones, trimming tools and B-frames make files that don't simply show everything from 0.
    struct Edit: Sendable {
        /// Where it begins in the stored video, and how much of it is used.
        var source: Double
        var length: Double
        /// Where that lands in the video people see.
        var start: Double
        var speed = 1.0
    }

    // MARK: Looking things up

    /// The picture on screen at a time: the last one that has appeared, or the first.
    func picture(at time: Double) -> Int {
        guard !time.isNaN else { return 0 }
        let t = time + tolerance
        var lo = 0, hi = times.count
        while lo < hi { let m = (lo + hi) / 2; if times[m] <= t { lo = m + 1 } else { hi = m } }
        return max(0, lo - 1)
    }
    /// The picture that a sample shows, or -1. Of several it is the first from a place in the film on (going backwards: the last up to there), or else the one closest to that.
    func picture(of sample: Int, from place: Int, backward: Bool = false) -> Int {
        guard !again.isEmpty, let all = again[sample] else { return Int(pictures[sample]) }
        return backward ? all.last { $0 <= place } ?? all[0] : all.first { $0 >= place } ?? all[all.count - 1]
    }
    /// The picture that appears closest to a time.
    func nearest(_ time: Double) -> Int { let i = picture(at: time); return i + 1 < count && times[i + 1] - time < time - times[i] ? i + 1 : i }

    /// Where a time is between two pictures: when the next one appears, and how far on the way to it the time is. nil when there is none, and
    /// where one stays for much longer than the others, as in recordings of a screen: nothing moves then until the next one is there.
    func way(at time: Double) -> (next: Double, part: Double)? {
        let p = picture(at: time)
        guard time.isFinite, p + 1 < count, times[p + 1] - times[p] < 3.5 / rate else { return nil }
        return (times[p + 1], ((time - times[p]) / (times[p + 1] - times[p])).clamped(0, 1))
    }

    /// The sample to begin with so that this one comes out right. Usually the last start before it; the one before that for pictures
    /// that are stored after a start but shown before it, as they can be made from the group before.
    func start(for sample: Int, except bad: Set<Int> = []) -> Int {
        let after = starts.partitioningIndex { $0 > sample }
        var i = max(0, after - 1), tries = 0
        while i > 0, stamps[Int(starts[i])] > stamps[sample] || (!bad.isEmpty && bad.contains(Int(starts[i]))) {
            i -= 1
            tries += 1
            if tries > 300 { return 0 }
        }
        return Int(starts[i])
    }

    /// The picture to begin with when a film is read in a row so that this one comes too: macOS' reader leaves out what is stored after a start but
    /// shown before it, unless it begins with something from before that start.
    func lead(to picture: Int) -> Int {
        let start = Int(starts[max(0, starts.partitioningIndex { $0 > samples[picture] } - 1)])
        var p = picture
        while p > 0, Int(samples[p]) > start, stamps[Int(samples[p])] < stamps[start] { p -= 1 }
        return p
    }

    // MARK: Making one

    /// Reads it from a track: about 0.1 ms for a thousand pictures. Empty when the track doesn't tell.
    /// - Parameters:
    ///   - trustsSpare: whether what the file says about samples nothing is made from is true for this codec.
    ///   - group: treat this many pictures as a group although each stands alone, where starting to read is slow.
    ///   - size: how many bytes the file has.
    init(_ track: AVAssetTrack, trustsSpare: Bool = true, group: Int = 1, size: Int = .max) {
        guard let c = track.makeSampleCursorAtFirstSampleInDecodeOrder() else { self.init(stamps: [], scale: 1, starts: []); return }
        var stamps: [Int64] = [], spare: [Bool] = [], starts: [Int32] = [], empty: Set<Int> = [], scale: Int32 = 0, isCut = false
        repeat {
            let t = c.presentationTimeStamp, info = c.currentSampleSyncInfo, place = c.currentSampleStorageRange
            let i = stamps.count
            if place.offset > 0, place.offset + place.length > Int64(size) { isCut = true; break }
            if scale == 0 { scale = max(1, t.timescale) }
            stamps.append(t.timescale == scale ? t.value : CMTimeConvertScale(t, timescale: scale, method: .default).value)
            spare.append(trustsSpare && info.sampleIsDroppable.boolValue)
            if i % group == 0, info.sampleIsFullSync.boolValue || info.sampleIsPartialSync.boolValue { starts.append(Int32(i)) }
            if place.offset >= 0, place.length == 0 { empty.insert(i) }
        } while c.stepInDecodeOrder(byCount: 1) == 1
        let segments: [AVAssetTrackSegment] = track.now("segments") ?? []
        let edits = segments.filter { !$0.isEmpty }.map { s -> Edit in
            let from = s.timeMapping.source, to = s.timeMapping.target
            let k = from.duration.seconds / to.duration.seconds
            return Edit(source: from.start.seconds, length: from.duration.seconds, start: to.start.seconds, speed: k.isFinite && k > 0 ? k : 1)
        }
        self.init(stamps: stamps, scale: Double(scale), starts: starts, spare: spare, empty: empty, edits: edits)
        if isCut, let last = times.last { self.isCut = true; end = min(end, last + 1 / rate) }
    }

    /// - Parameters:
    ///   - stamps: when each sample is shown, in units of 1/`scale` seconds, in stored order.
    ///   - edits: what is shown of it; none means all.
    init(stamps: [Int64], scale: Double, starts: [Int32], spare: [Bool] = [], empty: Set<Int> = [], edits: [Edit] = []) {
        guard !stamps.isEmpty else { return }
        self.stamps = stamps
        self.empty = empty
        self.spare = spare.isEmpty ? [Bool](repeating: false, count: stamps.count) : spare
        self.starts = starts.first == 0 ? starts : [0] + starts
        for (a, b) in zip(self.starts, self.starts.dropFirst() + [Int32(stamps.count)]) { longestGroup = max(longestGroup, Int(b - a)) }
        pictures = [Int32](repeating: -1, count: stamps.count)

        // What is shown before the first start but stored after it was made from pictures that were cut off.
        let first = Int(starts.first ?? 0)
        var order = stamps.indices.filter { !empty.contains($0) && ($0 <= first || stamps[$0] >= stamps[first]) }
        if zip(order, order.dropFirst()).contains(where: { stamps[$0] > stamps[$1] }) { order.sort { (stamps[$0], $0) < (stamps[$1], $1) } }
        func time(_ i: Int) -> Double { Double(stamps[order[i]]) / scale }

        let tiny = 1e-6
        for e in edits.isEmpty ? [Edit(source: min(0, time(0)), length: .infinity, start: min(0, time(0)))] : edits where e.length > 0 {
            var i = order.partitioningIndex { Double(stamps[$0]) / scale > e.source + tiny }
            i = max(0, i - 1)
            // Cut a hair before a picture ends, by rounding: begin with the next one.
            if i + 1 < order.count, time(i + 1) - e.source < 0.05 * (time(i + 1) - time(i)) { i += 1 }
            while i < order.count, time(i) < e.source + e.length - tiny {
                times.append(e.start + max(0, time(i) - e.source) / e.speed)
                samples.append(Int32(order[i]))
                let p = times.count - 1, s = order[i]
                if pictures[s] < 0 { pictures[s] = Int32(p) } else { again[s, default: [Int(pictures[s])]].append(p) }
                i += 1
            }
            end = max(end, e.start + e.length / e.speed)
        }
        findRate(tick: 1 / scale, begin: edits.first?.start ?? 0)
        if let last = times.last, !end.isFinite || end <= last { end = last + 1 / rate }
    }

    /// Works out the frame rate. Files round the times of their pictures (to 1/600 or 1/1000 of a second), so that at 30 pictures per
    /// second some come a little late. Where they fit the beat of a standard rate they are put exactly on it: otherwise pictures would be
    /// skipped and doubled in a composition of the same rate.
    private mutating func findRate(tick: Double, begin: Double) {
        let gaps = zip(times, times.dropFirst()).prefix(5000).map { $1 - $0 }.filter { $0 > 0 }.sorted()
        guard !gaps.isEmpty else { return }
        let usual = gaps[gaps.count / 2]
        let near = gaps.filter { $0 > usual * 0.3 && $0 < usual * 1.9 }
        let measured = Double(near.count) / near.reduce(0, +)
        let standard = FrameTable.standardRates.min { abs($0 / measured - 1) < abs($1 / measured - 1) } ?? 30
        let off = abs(standard / measured - 1)

        let beat = 1 / FrameRate(standard).value
        let slack = max(0.06 * beat, min(0.25 * beat, max(0.00055, 0.55 * tick)))
        // The first picture can be cut short by an edit; the ones after it tell where the beat is.
        var zero = times[1] - beat
        for t in [times[0], begin] where abs(zero - t) < slack { zero = t }
        if off < 0.006 {
            var fixed = times
            for i in times.indices {
                let n = ((times[i] - zero) / beat).rounded(), t = zero + n * beat
                if abs(t - times[i]) <= slack { fixed[i] = t } else if i > 0 { fixed = []; break }
                if i > 0, fixed[i] <= fixed[i - 1] { fixed = []; break }
            }
            if !fixed.isEmpty { times = fixed; steady = true }
        }
        let even = gaps.allSatisfy { abs($0 - usual) < 0.02 * usual }
        rate = steady ? FrameRate(standard).value : (off < 0.12 && !even ? standard : (measured * 1000).rounded() / 1000)
        tolerance = (0.01 / rate).clamped(1e-5, 1e-3)
    }

    static let standardRates: [Double] = [1, 2, 4, 5, 6, 8, 10, 12, 12.5, 15, 20, 23.976, 24, 25, 29.97, 30, 47.952, 48, 50, 59.94, 60, 72, 75, 90, 100, 119.88, 120, 144, 200, 239.76, 240]
}

extension RandomAccessCollection where Index == Int {
    /// The first position where `test` holds, when it holds for everything after it too.
    func partitioningIndex(where test: (Element) -> Bool) -> Int {
        var lo = startIndex, hi = endIndex
        while lo < hi { let m = (lo + hi) / 2; if test(self[m]) { hi = m } else { lo = m + 1 } }
        return lo
    }
}

extension NSObject {
    /// A property of an AVFoundation object, read right here. These getters wait until a local file has been looked at, which is what the
    /// threads that call us want. Swift only offers the same values with `await`, and waiting for that would tie up its shared threads.
    func now<T>(_ key: String) -> T? { value(forKey: key) as? T }
}
